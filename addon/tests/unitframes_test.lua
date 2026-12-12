-- UnitFrames.lua (F319 + F340, spec wow-forever-cleanroom/specs/plater-unit-frames.md s8): our secure unit frames replace
-- PlayerFrame, TargetFrame (+ ToT), FocusFrame, PetFrame and the party frames. Runs on the widget layer (wow_frames.lua); in combat
-- unit values are Mock.SECRET (compare/arith raise), so any Lua decision on one fails the test.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, U, combatSet
-- U[unit] = { name, class, level, hp, max, power, pmax, cls (classification), dead, offline, threat, debuff, player }
local function unitState()
    return {
        player = { name = "Maltahl", class = "SHAMAN", level = 60, hp = 4000, max = 5000, power = 3000, pmax = 5515, player = true },
        target = { name = "Gruul Pup", level = 61, hp = 9000, max = 10000, power = 0, pmax = 0, cls = "elite" },
        party1 = { name = "Brannoc", class = "WARRIOR", level = 60, hp = 6000, max = 6000, power = 40, pmax = 100, player = true },
        party2 = { name = "Morrabelle", class = "PRIEST", level = 59, hp = 0, max = 3500, power = 0, pmax = 4000, player = true, dead = true },
        party3 = { name = "Ilvara", class = "MAGE", level = 58, hp = 3000, max = 3000, power = 100, pmax = 4000, player = true, offline = true },
    }
end
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    for k in pairs(_G) do if type(k) == "string" and (k:find("^TorporSimUF_") or k:find("^TorporSimOptUF_")) then _G[k] = nil end end -- a fresh client: no frames from the last setup
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    U = unitState()
    local function u(x) return U[x] end
    local function sec(v) if Mock.combat then return Mock.SECRET end return v end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.UnitExists = function(x) return u(x) ~= nil end
    _G.UnitGUID = function(x) return u(x) and ("Player-1-" .. x) or nil end
    _G.UnitName = function(x) return u(x) and u(x).name end
    _G.UnitLevel = function(x) return u(x) and u(x).level or 0 end
    _G.UnitClass = function(x) local s = u(x); return s and s.class, s and s.class end
    _G.UnitIsPlayer = function(x) return u(x) and u(x).player or false end
    _G.UnitHealth = function(x) return u(x) and sec(u(x).hp) end
    _G.UnitHealthMax = function(x) return u(x) and sec(u(x).max) end
    _G.UnitPower = function(x) return u(x) and sec(u(x).power) end
    _G.UnitPowerMax = function(x) return u(x) and sec(u(x).pmax) end
    _G.UnitPowerType = function() return 0, "MANA" end
    _G.UnitIsDead = function(x) return u(x) and u(x).dead or false end
    _G.UnitIsDeadOrGhost = _G.UnitIsDead
    _G.UnitIsConnected = function(x) return u(x) and not u(x).offline end
    _G.UnitClassification = function(x) return u(x) and u(x).cls or "normal" end
    _G.UnitThreatSituation = function(x) local s = u(x); if not (s and s.threat) then return nil end; return sec(s.threat) end
    _G.UnitIsTapDenied = function() return false end
    _G.UnitReaction = function(x) return u(x) and not u(x).player and 2 or 5 end
    _G.UnitIsGroupLeader = function(x) return x == "party1" end
    _G.GetRaidTargetIndex = function() return nil end
    _G.IsResting = function() return false end
    _G.UnitAffectingCombat = function() return Mock.combat end
    _G.UnitInRange = function() return true, true end
    _G.SetPortraitTexture = function(tex) tex._portrait = true end
    _G.C_UnitAuras = { GetAuraDataByIndex = function(x, i, f) if i == 1 and f == "HARMFUL|RAID" and u(x) and u(x).debuff then return { name = "Curse" } end end }
    _G.RegisterUnitWatch = function(f) f._watch = "unitwatch"; f:Show() end
    if opts.noUnitWatch then _G.RegisterUnitWatch = nil end
    _G.UnregisterUnitWatch = function(f) f._watch = nil end
    _G.RegisterStateDriver = function(f, k, v) f._driver = { k, v } end
    _G.UnregisterStateDriver = function(f) f._driver = nil end
    _G.C_UI = { Reload = function() _G.reloaded = true end }
    _G.reloaded = nil
    -- Blizzard's frames, with an event each (they must stay registered)
    for _, n in ipairs({ "PlayerFrame", "TargetFrame", "FocusFrame", "PetFrame", "PartyFrame" }) do
        local f = W.CreateFrame("Frame", n, _G.UIParent)
        f:SetSize(200, 60); f:SetPoint("CENTER"); f:EnableMouse(true); f:RegisterEvent("UNIT_HEALTH")
    end
    -- every SetAttribute on a secure frame in combat is a taint error in the client
    combatSet = 0
    local real = W.CreateFrame
    _G.CreateFrame = function(kind, name, parent, tmpl, id)
        local f = real(kind, name, parent, tmpl, id)
        if tostring(tmpl or ""):find("SecureUnitButtonTemplate", 1, true) then
            local sa = f.SetAttribute
            f.SetAttribute = function(s, k, v) if Mock.combat then combatSet = combatSet + 1 end; return sa(s, k, v) end
        end
        return f
    end
    Mock.combat = opts.combat or false
    local ns = Mock.load("Secrets", "Settings", "Swap", "Profiles", "Arrange", "Tools", "AuraFilter", "MobHealth", "UnitFrames")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.UnitFrames
end
local function combat(on) Mock.combat = on; W.Fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED") end
local function frame(unit) return _G["TorporSimUF_" .. unit] end

function T.test_default_on_for_new_install_off_for_upgrade()
    local _, UF = setup()
    eq(UF.On(), true, "new install: on")
    _, UF = setup({ db = { lastSeenVersion = "4.19.5" } })
    eq(UF.On(), false, "upgrade: off until switched on")
    assert(not frame("player"), "off: no frames made")
    eq(_G.PlayerFrame:GetAlpha(), 1, "off: Blizzard's untouched")
end

function T.test_created_out_of_combat_only()
    local _, UF = setup({ combat = true })
    assert(not frame("player"), "login in combat: nothing made")
    eq(_G.PlayerFrame:GetAlpha(), 1, "Blizzard's frames show until then")
    combat(false)
    assert(frame("player") and frame("target") and frame("party1"), "made after combat")
    eq(UF.built, true)
end

function T.test_secure_attributes()
    setup()
    local f = frame("target")
    eq(f:GetAttribute("unit"), "target"); eq(f:GetAttribute("*type1"), "target"); eq(f:GetAttribute("*type2"), "togglemenu")
    eq(frame("player"):GetAttribute("toggleForVehicle"), true, "vehicle swap attribute")
    combat(true)
    W.Fire("PLAYER_TARGET_CHANGED"); W.Fire("GROUP_ROSTER_UPDATE"); W.Fire("UNIT_HEALTH", "target"); W.Fire("UNIT_PET", "player")
    eq(combatSet, 0, "no SetAttribute in combat")
end

function T.test_unitwatch_or_statedriver()
    local _, UF = setup()
    eq(frame("target")._watch, "unitwatch"); eq(UF.watch, "unitwatch")
    _, UF = setup({ noUnitWatch = true })
    eq(UF.watch, "statedriver", "fallback")
    eq(frame("target")._driver[2], "[@target,exists] show; hide")
    eq(frame("party1")._driver[2], "[group:raid] hide; [@party1,exists] show; hide", "party hidden in raid by default")
end

function T.test_blizzard_hidden_not_unregistered()
    setup()
    for _, n in ipairs({ "PlayerFrame", "TargetFrame", "FocusFrame", "PetFrame", "PartyFrame" }) do
        local f = _G[n]
        eq(f:GetAlpha(), 0, n .. " alpha"); eq(f:IsMouseEnabled(), false, n .. " mouse")
        eq(f:IsEventRegistered("UNIT_HEALTH"), true, n .. " events kept")
        eq(f:IsVisible(), false, n .. " parked under a hidden parent")
    end
end

-- a frame switched on after login (Settings, John, a profile switch) parks its Blizzard twin too: never both on screen
function T.test_frame_switched_on_later_parks_blizzard()
    local _, UF = setup({ db = { unitframes = { Default = { frames = { focus = false } } } } })
    eq(_G.FocusFrame:GetAlpha(), 1, "focus off at login: Blizzard's stays")
    UF.SetFrame("focus", true)
    eq(_G.FocusFrame:GetAlpha(), 0, "focus on: Blizzard's parked")
    eq(_G.FocusFrame:IsVisible(), false)
end

function T.test_toggle_back_requires_reload()
    local ns, UF = setup()
    UF.SetOn(false)
    eq(UF.ReloadPending(), true, "pending")
    eq(_G.PlayerFrame:GetAlpha(), 0, "nothing unhidden live")
    assert(frame("player"):IsShown(), "ours stay until the reload")
    combat(true)
    eq(UF.Reload(), false, "no reload in combat")
    combat(false)
    eq(UF.Reload(), true); eq(_G.reloaded, true)
    UF.SetOn(true)
    eq(UF.ReloadPending(), false, "switched back on: nothing pending")
    assert(ns.Tools.reg["unitframes.status"])
end

function T.test_health_secret_sinks()
    setup()
    local f = frame("target")
    local got = {}
    local sv = f.health.SetValue
    f.health.SetValue = function(s, v) got[#got + 1] = rawequal(v, Mock.SECRET); return sv(s, v) end
    combat(true)
    W.Fire("UNIT_HEALTH", "target")
    eq(got[#got], true, "secret went straight into the StatusBar")
    eq(#W.S.errors, 0, "no compare on a secret: " .. tostring(W.S.errors[1] and W.S.errors[1].msg))
    combat(false)
    W.Fire("UNIT_HEALTH", "target")
    eq(f.health:GetValue(), 9000)
    eq(f.hpText:GetText(), "90%", "plain text out of combat")
end

function T.test_power_secret_sinks()
    setup()
    local f = frame("player")
    local got
    local sv = f.power.SetValue
    f.power.SetValue = function(s, v) got = rawequal(v, Mock.SECRET); return sv(s, v) end
    combat(true)
    W.Fire("UNIT_POWER_UPDATE", "player")
    eq(got, true, "secret power into the bar")
    eq(#W.S.errors, 0, tostring(W.S.errors[1] and W.S.errors[1].msg))
    combat(false)
    W.Fire("UNIT_POWER_UPDATE", "player")
    eq(f.power:GetValue(), 3000)
end

function T.test_party_offline_dead_texts()
    setup()
    W.Fire("GROUP_ROSTER_UPDATE")
    eq(frame("party2").hpText:GetText(), "Dead")
    eq(frame("party3").hpText:GetText(), "Offline")
    local r = frame("party3").health:GetStatusBarTexture():GetVertexColor()
    assert(r < 0.6, "offline bar is grey")
    eq(frame("party1").leader:IsShown(), true, "leader icon")
end

function T.test_classification_border()
    local _, UF = setup()
    local f = frame("target")
    local C = UF.CLASS_COLOURS
    for _, c in ipairs({ { "elite", "elite" }, { "worldboss", "boss" }, { "rare", "rare" }, { "rareelite", "rareelite" } }) do
        U.target.cls = c[1]
        W.Fire("UNIT_CLASSIFICATION_CHANGED", "target")
        eq(f.classKind, c[2], c[1])
        local r, g, b = f.edges[1]:GetVertexColor()
        eq(string.format("%.2f %.2f %.2f", r, g, b), string.format("%.2f %.2f %.2f", C[c[2]][1], C[c[2]][2], C[c[2]][3]), c[1] .. " top edge")
        eq(f.wings[1]:IsShown(), c[2] ~= "boss", "F340 dragon wings on elite/rare kinds")
    end
    U.target.cls = "rareelite"; W.Fire("UNIT_CLASSIFICATION_CHANGED", "target")
    local a = { f.edges[1]:GetVertexColor() }; local s = { f.edges[3]:GetVertexColor() }
    assert(a[3] ~= s[3], "rare-elite: gold and silver edges")
    U.target.cls = "normal"; W.Fire("UNIT_CLASSIFICATION_CHANGED", "target")
    eq(f.classKind, nil); eq(f.wings[1]:IsShown(), false)
end

function T.test_dispel_highlight_uses_aurafilter()
    local ns = select(1, setup())
    W.Fire("GROUP_ROSTER_UPDATE")
    eq(frame("party1").dispel:IsShown(), false)
    U.party1.debuff = true
    W.Fire("UNIT_AURA", "party1")
    eq(frame("party1").dispel:IsShown(), true, "Lua path without containers: client RAID filter")
    -- with containers: the AuraFilter dispel glow sits on the party health bars (no Lua read)
    local calls = {}
    ns.AuraFilter.HasContainers = function() return true end
    ns.AuraFilter.DispelGlow = function(bar, hostile, unit) calls[#calls + 1] = { bar, hostile, unit }; return {} end
    W.Fire("UNIT_AURA", "party2")
    ns.UnitFrames.Rebuild()
    local n = 0
    for _, c in ipairs(calls) do if c[2] == false then n = n + 1 end end
    assert(n >= 4, "DispelGlow on party frames: " .. n)
    for _, c in ipairs(calls) do assert(c[3] == "player" or tostring(c[3]):find("^party%d$"), "glow aimed at its unit: " .. tostring(c[3])) end
end

function T.test_aggro_border_secret_threat()
    local ns = select(1, setup())
    U.party1.threat = 3
    W.Fire("UNIT_THREAT_SITUATION_UPDATE", "party1")
    eq(frame("party1").aggro, true)
    combat(true)
    ns.Secrets.AtLeast = function(v, t) assert(rawequal(v, Mock.SECRET)); eq(t, 2); return false end
    W.Fire("UNIT_THREAT_SITUATION_UPDATE", "party1")
    eq(frame("party1").aggro, false, "secret threat through the F295 compare reader")
    eq(#W.S.errors, 0, tostring(W.S.errors[1] and W.S.errors[1].msg))
end

function T.test_execute_mark_through_mobhealth()
    local ns = select(1, setup())
    local seen
    ns.MobHealth.Indicator = function(regions, unit, pct) seen = { regions[1], unit, pct }; return "C2" end
    W.Fire("UNIT_HEALTH", "target")
    eq(seen[1], frame("target").exec); eq(seen[2], "target"); eq(seen[3], 20)
end

function T.test_profile_switch_in_combat_queued()
    local ns, UF = setup()
    UF.Cfg().frames.pet = false
    combat(true)
    eq(UF.Apply(), "queued")
    combat(false)
    eq(frame("pet")._watch, nil, "pet off after combat")
    eq(frame("pet"):IsShown(), false)
    -- a profile switch applies the other profile's frame set
    ns.Profiles.New("Healer")
    UF.Cfg().frames.party = false
    eq(UF.Apply(), "applied")
    eq(frame("party1"):IsShown(), false)
end

function T.test_settings_rows_and_john_tools()
    local ns, UF = setup()
    local p = W.CreateFrame("Frame", nil, _G.UIParent); p:SetSize(600, 2000); p:SetPoint("TOPLEFT")
    local h = UF.SettingsRows(p, -10)
    assert(h > 100, "rows height " .. tostring(h))
    assert(_G.TorporSimOptUF_on and _G.TorporSimOptUF_party, "master + per-frame boxes")
    local TL = ns.Tools
    for _, n in ipairs({ "unitframes.status", "unitframes.set_on", "unitframes.set_frame", "unitframes.set_health_text", "unitframes.set_party_in_raid", "unitframes.unlock" }) do
        assert(TL.reg[n], n)
    end
    local r = TL.Call("unitframes.status")
    eq(r.ok, true); eq(r.r.on, true); eq(r.r.frames.party, true)
    eq(TL.Call("unitframes.set_health_text", { mode = "both" }).ok, true)
    eq(UF.Cfg().health, "both")
    eq(TL.Call("unitframes.set_frame", { frame = "focus", on = false }).ok, true)
    eq(UF.Cfg().frames.focus, false)
    eq(TL.Call("unitframes.set_on", { on = false }).ok, true)
    eq(UF.ReloadPending(), true)
end

return T
