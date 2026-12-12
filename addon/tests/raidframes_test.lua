-- RaidFrames.lua (F320): a SecureGroupHeaderTemplate raid grid replaces CompactRaidFrameContainer; dispel highlight through the
-- AuraFilter container glow (F369/F295 presence, no Lua read) or the client's HARMFUL|RAID filter. Runs on the widget layer
-- (wow_frames.lua fakes the group header); in combat unit values are Mock.SECRET, so a Lua decision on one fails the test.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, R, combatSet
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
    local ns = Mock.load("Secrets", "Settings", "Swap", "Profiles", "Arrange", "Tools", "AuraFilter", "MobHealth", "UnitFrames", "RaidFrames")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.RaidFrames
end
local function combat(on) Mock.combat = on; W.Fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED") end
local function header() return _G.TorporSimRaidHeader end
local function child(i) return header():GetAttribute("child" .. i) end

function T.test_default_on_for_new_install_off_for_upgrade()
    local _, RF = setup()
    eq(RF.On(), true, "new install: on")
    _, RF = setup({ db = { lastSeenVersion = "4.19.5" } })
    eq(RF.On(), false, "upgrade: off until switched on")
    assert(not header(), "off: no header made")
    eq(_G.CompactRaidFrameContainer:GetAlpha(), 1, "off: Blizzard's untouched")
end

function T.test_header_attributes_and_precreated_buttons()
    local _, RF = setup({ combat = true })
    assert(not header(), "login in combat: nothing made")
    combat(false)
    local h = header()
    assert(h, "made after combat")
    eq(h:GetAttribute("template"), "SecureUnitButtonTemplate")
    eq(h:GetAttribute("showRaid"), true); eq(h:GetAttribute("showParty"), false); eq(h:GetAttribute("showSolo"), false)
    eq(h:GetAttribute("groupBy"), "GROUP"); eq(h:GetAttribute("groupingOrder"), "1,2,3,4,5,6,7,8")
    eq(h:GetAttribute("maxColumns"), 8); eq(h:GetAttribute("unitsPerColumn"), 5)
    eq(h:GetAttribute("startingIndex"), 1, "pre-create trick undone")
    local cfg = h:GetAttribute("initialConfigFunction")
    assert(cfg:find("'*type1', 'target'", 1, true) and cfg:find("'*type2', 'togglemenu'", 1, true), cfg)
    for i = 1, 40 do assert(child(i) and child(i).health, "button " .. i .. " pre-made and styled out of combat") end
    eq(child(11):IsShown(), false, "spare buttons hidden")
    eq(#RF.Buttons(), 40)
end

function T.test_blizzard_container_parked_not_unregistered()
    setup()
    local c = _G.CompactRaidFrameContainer
    eq(c:GetAlpha(), 0); eq(c:IsMouseEnabled(), false); eq(c:IsVisible(), false)
    eq(c:IsEventRegistered("GROUP_ROSTER_UPDATE"), true, "events kept")
end

function T.test_units_follow_roster_in_combat()
    local _, RF = setup()
    eq(child(1).unit, "raid1"); eq(child(1).name:GetText(), "Maltahl")
    eq(child(10).unit, "raid10")
    eq(RF.ButtonFor("raid7"), child(7))
    combat(true)
    roster(12)
    W.Fire("GROUP_ROSTER_UPDATE")
    eq(child(12).unit, "raid12", "a raider joining in combat gets a button")
    eq(child(12).name:GetText(), "Raider12")
    W.Fire("UNIT_HEALTH", "raid12")
    eq(combatSet, 0, "no SetAttribute from our code in combat")
    eq(#W.S.errors, 0, "no compare on a secret: " .. tostring(W.S.errors[1] and W.S.errors[1].msg))
end

function T.test_health_secret_sinks()
    setup()
    local b = child(3)
    local got
    local sv = b.health.SetValue
    b.health.SetValue = function(s, v) got = rawequal(v, Mock.SECRET); return sv(s, v) end
    combat(true)
    W.Fire("UNIT_HEALTH", "raid3")
    eq(got, true, "secret straight into the bar")
    eq(#W.S.errors, 0, tostring(W.S.errors[1] and W.S.errors[1].msg))
    combat(false)
    W.Fire("UNIT_HEALTH", "raid3")
    eq(b.health:GetValue(), 3000)
end

function T.test_dead_offline_and_range()
    local _, RF = setup()
    R.raid2.dead, R.raid2.hp = true, 0
    R.raid4.offline = true
    R.raid5.far = true
    W.Fire("GROUP_ROSTER_UPDATE")
    eq(child(2).hpText:GetText(), "Dead")
    eq(child(4).hpText:GetText(), "Offline")
    RF.Tick()
    assert(child(5):GetAlpha() < 1, "out of range faded")
    eq(child(6):GetAlpha(), 1)
end

function T.test_dispel_lua_path_and_container_glow()
    local ns, RF = setup()
    eq(child(2).dispel:IsShown(), false)
    R.raid2.debuff = true
    W.Fire("UNIT_AURA", "raid2")
    eq(child(2).dispel:IsShown(), true, "no containers: the client's HARMFUL|RAID filter")
    -- containers: one glow per button, aimed at its unit (no Lua read); a unit change in combat waits for combat to end
    local glows = {}
    ns.AuraFilter.HasContainers = function() return true end
    ns.AuraFilter.DispelGlow = function(bar, hostile, unit)
        local g = { unit = unit, hostile = hostile, shown = true }
        function g.SetUnit(s, x) s.unit = x end
        function g.Hide(s) s.shown = false end
        function g.Show(s) s.shown = true end
        glows[#glows + 1] = g
        return g
    end
    RF.Rebuild()
    eq(#glows, 40, "one glow per button")
    eq(child(2).glow.unit, "raid2"); eq(child(2).glow.hostile, false)
    eq(child(2).dispel:IsShown(), false, "the glow replaces the Lua texture")
    combat(true)
    roster(12); W.Fire("GROUP_ROSTER_UPDATE")
    local g = child(12).glowC
    eq(child(12).glow, nil, "stale glow off in combat"); eq(g.shown, false)
    combat(false)
    eq(child(12).glow, g); eq(g.unit, "raid12", "re-aimed after combat"); eq(g.shown, true)
end

function T.test_group_by_queued_in_combat()
    local _, RF = setup()
    combat(true)
    eq(RF.SetGroupBy("CLASS"), "queued")
    eq(header():GetAttribute("groupBy"), "GROUP")
    combat(false)
    eq(header():GetAttribute("groupBy"), "CLASS")
    assert(header():GetAttribute("groupingOrder"):find("WARRIOR"), "class order")
    eq(RF.SetGroupBy("ROLE"), "applied")
    eq(header():GetAttribute("groupBy"), "ASSIGNEDROLE")
    eq(RF.SetGroupBy("nope"), false)
end

function T.test_toggle_back_requires_reload()
    local _, RF = setup()
    RF.SetOn(false)
    eq(RF.ReloadPending(), true)
    eq(_G.CompactRaidFrameContainer:GetAlpha(), 0, "nothing unhidden live")
    RF.SetOn(true)
    eq(RF.ReloadPending(), false)
end

function T.test_settings_rows_and_john_tools()
    local ns, RF = setup()
    local p = W.CreateFrame("Frame", nil, _G.UIParent); p:SetSize(600, 600); p:SetPoint("TOPLEFT")
    local h = RF.SettingsRows(p, -10)
    assert(h > 40, "rows height " .. tostring(h))
    assert(_G.TorporSimOptRF_on, "master box")
    local TL = ns.Tools
    for _, n in ipairs({ "raidframes.status", "raidframes.set_on", "raidframes.set_group_by", "raidframes.unlock" }) do assert(TL.reg[n], n) end
    local r = TL.Call("raidframes.status")
    eq(r.ok, true); eq(r.r.on, true); eq(r.r.group_by, "GROUP"); eq(r.r.shown, 10)
    eq(TL.Call("raidframes.set_group_by", { by = "ROLE" }).ok, true)
    eq(header():GetAttribute("groupBy"), "ASSIGNEDROLE")
    eq(TL.Call("raidframes.set_on", { on = false }).ok, true)
    eq(RF.ReloadPending(), true)
end

return T
