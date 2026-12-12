-- Nameplates.lua (F322, spec wow-forever-cleanroom/specs/plater-nameplates.md s9): our plates replace Blizzard's. Fake plate driver on the
-- widget layer (wow_frames.lua); in combat unit values are Mock.SECRET (compare/arith raise), so a Lua decision on one fails the test.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, U, plates, created, hideCalls, cvars, fakeSelect
local function unitState()
    return {
        nameplate1 = { name = "Gruul Pup", level = 61, hp = 9000, max = 10000, guid = "Creature-0-1-2-3-1234-0000A", reaction = 2, cls = "elite" },
        nameplate2 = { name = "Bandit", level = 60, hp = 500, max = 5000, guid = "Creature-0-1-2-3-4321-0000B", reaction = 2, cls = "normal" },
        nameplate3 = { name = "Aldor", surname = "Brightwater", level = 60, hp = 500, max = 5000, guid = "Player-1-0000C", reaction = 2, player = true, class = "MAGE" },
        target = { name = "Gruul Pup", hp = 9000, max = 10000, guid = "Creature-0-1-2-3-1234-0000A" },
    }
end
local function sec(v) if Mock.combat then return Mock.SECRET end return v end

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    U = unitState()
    plates, created, hideCalls, cvars, fakeSelect = {}, 0, 0, {}, nil
    local function u(x) return U[x] end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.UnitExists = function(x) return u(x) ~= nil end
    _G.UnitGUID = function(x) if not u(x) then return nil end if u(x).guidSecret then return Mock.SECRET end return u(x).guid end
    _G.UnitName = function(x) return u(x) and u(x).name, u(x) and u(x).surname end
    _G.UnitLevel = function(x) return u(x) and u(x).level or 0 end
    _G.UnitClass = function(x) local s = u(x); return s and s.class, s and s.class end
    _G.UnitIsPlayer = function(x) return u(x) and u(x).player or false end
    _G.UnitHealth = function(x) return u(x) and sec(u(x).hp) end
    _G.UnitHealthMax = function(x) return u(x) and sec(u(x).max) end
    _G.UnitClassification = function(x) return u(x) and u(x).cls or "normal" end
    _G.UnitThreatSituation = function(_, x) local s = u(x); if not (s and s.threat) then return nil end; return sec(s.threat) end
    _G.UnitIsUnit = function() return false end
    _G.hooksecurefunc = function(t, name, fn) -- post-hook like the client's (the mock's lives in Mock.client, not loaded here)
        if type(t) == "string" then t, name, fn = _G, t, name end
        local orig = t[name]
        t[name] = function(...) local r = { orig(...) }; W.safe(fn, ...); return unpack(r) end
    end
    _G.UnitIsTapDenied = function(x) return u(x) and u(x).tapped or false end
    _G.UnitReaction = function(x) return u(x) and u(x).reaction or 4 end
    _G.UnitCanAttack = function() return true end
    _G.UnitIsQuestBoss = function(x) return u(x) and u(x).questBoss or false end
    _G.UnitAffectingCombat = function() return Mock.combat end
    _G.UnitGroupRolesAssigned = function() return opts.role or "NONE" end
    _G.IsInGroup = function() return opts.grouped or false end
    _G.GetRaidTargetIndex = function() return nil end
    _G.UnitInRange = function(x) local s = u(x); if s and s.rangeSecret then return Mock.SECRET, true end return true, true end
    _G.UnitCastingInfo = function(x) local s = u(x); if s and s.cast then return s.cast.name, "", 136243, 1000, 2500, false, "cid", s.cast.notInt, s.cast.id end end
    _G.UnitChannelInfo = function() return nil end
    _G.CreateColor = function(r, g, b, a) return { GetRGBA = function() return r, g, b, a end } end
    _G.C_CurveUtil = nil
    _G.C_NamePlate = { GetNamePlateForUnit = function(x) return plates[x] end, GetNamePlates = function() local l = {} for _, p in pairs(plates) do l[#l + 1] = p end table.sort(l, function(a, b) return a._seq < b._seq end) return l end }
    _G.C_NamePlateManager = { SetNamePlateSimplified = function(x, v) cvars.simplified = { x, v } end }
    _G.C_CVar = { SetCVar = function(k, v) cvars[k] = v; return true end, GetCVar = function(k) return cvars[k] end }
    _G.C_AddOns = { IsAddOnLoaded = function(n) return opts.addon == n end }
    local real = W.CreateFrame
    _G.CreateFrame = function(kind, name, parent, tmpl, id)
        local f = real(kind, name, parent, tmpl, id)
        created = created + 1
        f.SetAlphaFromBoolean = function(s, flag, a, b) s._sab = { flag, a, b } end
        return f
    end
    Mock.combat = false
    local ns = Mock.load("Secrets", "Settings", "Profiles", "Tools", "AuraFilter", "MobHealth", "Nameplates")
    ns.Secrets.SetOn(nil, opts.readers == true)
    if opts.readers ~= true then ns.Secrets.Select = function(flag, a, b)
        if not (_G.issecretvalue and _G.issecretvalue(flag)) then if flag then return a end return b end
        if fakeSelect then fakeSelect[#fakeSelect + 1] = a end
        if fakeSelect and fakeSelect.on then return a end
        return nil
    end end
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    Mock.combat = opts.combat or false -- plates are switched on at login out of combat; the test then fights
    return ns, ns.Nameplates
end
-- a fake Blizzard plate with its UnitFrame; unit token nameplateN
local function newPlate(n, o)
    o = o or {}
    local p = W.CreateFrame("Frame", nil, _G.UIParent)
    local uf = W.CreateFrame("Frame", nil, p)
    uf:EnableMouse(true)
    local hide = uf.Hide
    uf.Hide = function(s) hideCalls = hideCalls + 1; return hide(s) end
    p.UnitFrame = uf
    p._forbidden, p._canHit = o.forbidden or false, o.canHit ~= false
    p.IsForbidden = function(s) return s._forbidden end
    p.CanChangeHitTestPoints = function(s) return s._canHit end
    p.ClearAllHitTestPoints = function(s) s._hitCleared = true end
    p.SetAllHitTestPoints = function(s, f) s._hit = f end
    p.SetStackingBoundsFrame = function(s, f) s._stack = f end
    plates["nameplate" .. n] = p
    W.Fire("NAME_PLATE_CREATED", p)
    return p, "nameplate" .. n
end
local function add(n, o) local p, unit = newPlate(n, o); W.Fire("NAME_PLATE_UNIT_ADDED", unit); return p, unit end
local function combat(on) Mock.combat = on; W.Fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED") end
local RED, BLUE = { 1, 0, 0 }, { 0, 0, 1 }

---------------------------------------------------------------- pure logic
function T.test_npc_id_from_guid_guarded()
    local _, NP = setup()
    eq(NP.NpcID("Creature-0-1-2-3-1234-0000A"), 1234)
    eq(NP.NpcID("Vehicle-0-1-2-3-77-0000A"), 77)
    eq(NP.NpcID("Player-1-0000C"), nil, "players have no npc id")
    eq(NP.NpcID(Mock.SECRET), nil, "secret guid: no npc features")
    eq(NP.NpcID(nil), nil)
end

function T.test_colour_precedence()
    local _, NP = setup()
    local all = { npc = RED, threat = { 0, 1, 0 }, threatBar = true, tapped = true, quest = { 1, 1, 0 }, player = true, class = { 0, 0, 1 }, reaction = { 0.5, 0.5, 0.5 } }
    local function pick(drop) local c = {}; for k, v in pairs(all) do if k ~= drop then c[k] = v end end return select(2, NP.Colour(c)) end
    eq(pick(nil), "npc"); eq(pick("npc"), "threat"); eq(NP.Colour({ threat = all.threat, threatBar = false, tapped = true }) and select(2, NP.Colour({ threat = all.threat, threatBar = false, tapped = true })), "tapped", "threat off: tapped")
    local c = {}; for k, v in pairs(all) do if k ~= "npc" and k ~= "threat" then c[k] = v end end
    eq(select(2, NP.Colour(c)), "tapped")
    c.tapped = nil; eq(select(2, NP.Colour(c)), "quest")
    c.quest = nil; eq(select(2, NP.Colour(c)), "class")
    c.class = nil; eq(select(2, NP.Colour(c)), "reaction")
    -- threat wins option: an NPC colour yields while the mob attacks you
    local r, src = NP.Colour({ npc = RED, threat = BLUE, threatBar = true, threatWins = true })
    eq(src, "threat"); eq(r[3], 1)
end

function T.test_threat_state_per_role()
    local _, NP = setup()
    eq(NP.ThreatState("tank", 3, {}), "aggro"); eq(NP.ThreatState("tank", 2, {}), "aggro")
    eq(NP.ThreatState("tank", 1, {}), "low"); eq(NP.ThreatState("tank", 0, {}), "none")
    eq(NP.ThreatState("tank", 0, { otherTank = true }), "othertank")
    eq(NP.ThreatState("tank", nil, { inCombat = false }), "idle")
    eq(NP.ThreatState("dps", 3, {}), "aggro"); eq(NP.ThreatState("dps", 1, {}), "high")
    eq(NP.ThreatState("dps", 0, {}), "none"); eq(NP.ThreatState("dps", 0, { attackingGroup = true }), "group")
    eq(NP.ThreatState("dps", 0, { solo = true }), "solo")
    eq(NP.ThreatState("dps", 3, { tapped = true }), "tapped")
end

function T.test_role_assigned_override_and_stance()
    local _, NP = setup({ role = "TANK" })
    eq(NP.Role(), "tank")
    _, NP = setup({ role = "DAMAGER" })
    eq(NP.Role(), "dps")
    NP.Cfg().role = "tank"; eq(NP.Role(), "tank", "I am tank override")
end

function T.test_threat_secret_falls_back()
    local _, NP = setup({ combat = true })
    U.nameplate1.threat = 3
    eq(NP.ReadThreat("nameplate1"), nil, "secret status, readers off: unknown")
    local _, unit = add(1)
    local st = NP.State(plates[unit])
    eq(st.colourSource, "reaction", "base colour kept, no error")
end

function T.test_execute_line_position_and_alpha_curve()
    local _, NP = setup()
    eq(NP.ExecuteLine(100, 20), 20); eq(NP.ExecuteLine(140, 20), 28)
end

function T.test_range_alphas_plain_lua()
    local _, NP = setup()
    local a, b = NP.RangeAlphas("none", false); eq(a, 1); eq(b, 1)
    NP.Cfg().nonTargetAlpha, NP.Cfg().rangeAlpha = 0.7, 0.4
    a, b = NP.RangeAlphas("target", false); eq(a, 0.7); eq(b, 0.7)
    a, b = NP.RangeAlphas("target", true); eq(a, 1); eq(b, 1)
    a, b = NP.RangeAlphas("range", false); eq(a, 1); eq(b, 0.4)
    a, b = NP.RangeAlphas("both", false); eq(a, 0.7); assert(math.abs(b - 0.28) < 1e-9)
    a, b = NP.RangeAlphas("both", true); eq(a, 1); eq(b, 0.4)
end

function T.test_same_unit_by_guid()
    local _, NP = setup()
    eq(NP.SameUnit("nameplate1", "target"), true)
    eq(NP.SameUnit("nameplate2", "target"), false)
    U.nameplate1.guidSecret = true
    _G.UnitIsUnit = function() error("compared a secret token") end
    eq(NP.SameUnit("nameplate1", "target"), false, "secret guid, no way to compare: no highlight")
    _G.C_Secrets = { CanCompareUnitTokens = function() return true end }
    _G.UnitIsUnit = function() return true end
    eq(NP.SameUnit("nameplate1", "target"), true, "tokens comparable: UnitIsUnit")
end

function T.test_cast_colour_order_and_select()
    local _, NP = setup()
    local cols = { base = { 1, 1, 1 }, important = { 0.1, 0.1, 0.1 }, range = { 0.2, 0.2, 0.2 }, shield = { 0.3, 0.3, 0.3 } }
    fakeSelect = { on = true }
    local r, g, b = NP.CastColour(cols, { important = Mock.SECRET, range = Mock.SECRET, notInt = Mock.SECRET })
    -- one pass per colour after the base: important, range, shield (3 channels each), in that order
    eq(#fakeSelect, 9, "three passes of three channels")
    eq(fakeSelect[1], 0.1); eq(fakeSelect[4], 0.2); eq(fakeSelect[7], 0.3)
    eq(r, 0.3, "shield colour wins when every flag picks")
    fakeSelect = { on = false }
    r = NP.CastColour(cols, { important = Mock.SECRET, range = Mock.SECRET, notInt = Mock.SECRET })
    eq(r, 1, "R4 off: the regular colour")
    r = NP.CastColour(cols, { notInt = true })
    eq(r, 0.3, "plain true: shield colour")
    r = NP.CastColour(cols, { important = true })
    eq(r, 0.1, "plain important")
end

function T.test_surname_join()
    local _, NP = setup()
    eq(NP.DisplayName("Aldor", "Brightwater", true, "-"), "Aldor-Brightwater")
    eq(NP.DisplayName("Aldor", "Brightwater", false, "-"), "Aldor")
    eq(NP.DisplayName("Aldor", nil, true, "-"), "Aldor")
    eq(NP.DisplayName("Aldor", "", true), "Aldor")
    assert(NP.DisplayName("Aldor", "Brightwater", true):find("Brightwater"), "default separator")
end

function T.test_quest_mob_cache_invalidated()
    local _, NP = setup()
    local n = 0
    NP.QuestSource = function(npc) n = n + 1; return npc == 1234 end
    eq(NP.QuestMob("nameplate1", 1234), true); eq(NP.QuestMob("nameplate1", 1234), true); eq(n, 1, "cached by npc id")
    W.Fire("QUEST_LOG_UPDATE")
    eq(NP.QuestMob("nameplate1", 1234), true); eq(n, 2, "cache cleared by QUEST_LOG_UPDATE")
    U.nameplate2.questBoss = true
    eq(NP.QuestMob("nameplate2", nil), true, "UnitIsQuestBoss")
end

function T.test_other_nameplate_addon_disables()
    local ns, NP = setup({ addon = "Plater" })
    eq(NP.Conflict(), "Plater"); eq(NP.On(), false)
    local p = add(1)
    eq(p.UnitFrame:GetAlpha(), 1, "Blizzard's plate untouched")
    eq(NP.SetOn(true), false, "the toggle is refused")
    assert(ns.Nameplates.Conflict())
end

---------------------------------------------------------------- frame layer
function T.test_default_on_for_new_install_off_for_upgrade()
    local _, NP = setup(); eq(NP.On(), true)
    _, NP = setup({ db = { lastSeenVersion = "4.19.5" } }); eq(NP.On(), false)
    local p = add(1); eq(p.UnitFrame:GetAlpha(), 1, "off: Blizzard's plates stay")
end

function T.test_created_builds_once()
    local _, NP = setup()
    local p, unit = newPlate(1)
    W.Fire("NAME_PLATE_UNIT_ADDED", unit)
    local n = created
    W.Fire("NAME_PLATE_UNIT_REMOVED", unit); W.Fire("NAME_PLATE_UNIT_ADDED", unit); W.Fire("NAME_PLATE_UNIT_REMOVED", unit); W.Fire("NAME_PLATE_UNIT_ADDED", unit)
    eq(created, n, "no frame made after the first build")
    W.Fire("NAME_PLATE_CREATED", p); eq(created, n, "a second CREATED for the same plate builds nothing")
    assert(NP.State(p).root, "visual tree exists")
    eq(rawget(p, "torpor"), nil, "nothing stored on Blizzard's frame")
end

function T.test_replace_hides_blizzard_alpha_not_hide()
    local _, NP = setup()
    local p = add(1)
    eq(p.UnitFrame:GetAlpha(), 0); eq(hideCalls, 0, "Hide never called")
    eq(p.UnitFrame:IsEventRegistered("UNIT_HEALTH") ~= nil, true)
    eq(p.UnitFrame:IsMouseEnabled(), false)
    p.UnitFrame:Show()
    eq(p.UnitFrame:GetAlpha(), 0, "the Show post-hook keeps it hidden")
    eq(cvars.simplified[1], "nameplate1"); eq(cvars.simplified[2], false)
end

function T.test_forbidden_plate_untouched()
    local _, NP = setup()
    local p = add(1, { forbidden = true })
    eq(p.UnitFrame:GetAlpha(), 1); eq(NP.State(p), nil, "no state, no child frame"); eq(#p._children, 1, "only Blizzard's UnitFrame")
    eq(p._hit, nil); eq(p._stack, nil)
end

function T.test_toggle_back_restores_alpha()
    local _, NP = setup()
    local p1, p2 = add(1), add(2)
    NP.SetOn(false)
    eq(p1.UnitFrame:GetAlpha(), 1); eq(p2.UnitFrame:GetAlpha(), 1)
    eq(NP.State(p1).root:IsShown(), false, "ours hidden")
    eq(p1.UnitFrame:IsMouseEnabled(), true)
    NP.SetOn(true)
    eq(p1.UnitFrame:GetAlpha(), 0); eq(p2.UnitFrame:GetAlpha(), 0); eq(NP.State(p1).root:IsShown(), true)
    eq(hideCalls, 0)
end

function T.test_toggle_in_combat_queued()
    local _, NP = setup()
    local p = add(1)
    combat(true)
    eq(NP.SetOn(false), "queued")
    eq(p.UnitFrame:GetAlpha(), 0, "nothing changes in combat")
    combat(false)
    eq(p.UnitFrame:GetAlpha(), 1, "applied on PLAYER_REGEN_ENABLED"); eq(NP.On(), false)
end

function T.test_cvar_write_never_in_combat()
    local _, NP = setup()
    combat(true)
    eq(NP.SetCVar("nameplateShowEnemies", "1"), "queued"); eq(cvars.nameplateShowEnemies, nil, "no write in combat")
    eq(NP.Cfg().cvars.nameplateShowEnemies, "1", "saved in the profile")
    combat(false)
    eq(cvars.nameplateShowEnemies, "1", "written after combat")
    eq(NP.SetCVar("nameplateMaxDistance", "40"), "set"); eq(cvars.nameplateMaxDistance, "40")
end

function T.test_secret_health_uses_sinks()
    local _, NP = setup({ combat = true })
    local p = add(1)
    local bar, got = NP.State(p).health, nil
    bar.SetValue = function(_, v) got = v end
    W.Fire("UNIT_HEALTH", "nameplate1")
    assert(rawequal(got, Mock.SECRET), "the secret value reached SetValue untouched")
end

function T.test_execute_line_drawn_without_health_and_alpha_curve()
    local _, NP = setup({ combat = true })
    local pts = {}
    _G.C_CurveUtil = { CreateColorCurve = function()
        local c = { pts = {} }
        function c:SetType() end
        function c:AddPoint(x, y) self.pts[#self.pts + 1] = { x, y } end
        function c:Evaluate(x) local out = self.pts[1][2]; for _, p in ipairs(self.pts) do if x >= p[1] then out = p[2] end end return out end
        return c
    end }
    _G.UnitHealthPercent = function(u, _, curve) return curve:Evaluate(U[u].hp / U[u].max) end
    local p = add(2) -- 10 % health
    local st = NP.State(p)
    eq(select(4, st.execLine:GetPoint(1)), NP.ExecuteLine(NP.Cfg().width, NP.Cfg().execute), "line at the threshold, health secret")
    eq(st.exec:GetAlpha(), NP.Cfg().executeAlpha, "10 %: alpha")
    U.nameplate2.hp = 2500
    W.Fire("UNIT_HEALTH", "nameplate2")
    eq(st.exec:GetAlpha(), 0, "50 %: 0")
end

function T.test_hit_test_and_stacking_frames()
    local _, NP = setup()
    local p = add(1)
    local st = NP.State(p)
    eq(p._hit, st.hit); eq(p._stack, st.stack); eq(p._hitCleared, true)
    eq(st.stack:GetWidth(), NP.Cfg().width); eq(st.hit:GetHeight(), NP.Cfg().clickHeight)
    local q = add(2, { canHit = false })
    eq(q._hit, nil, "SetAllHitTestPoints only when CanChangeHitTestPoints"); eq(q._stack, NP.State(q).stack)
end

function T.test_secret_range_uses_alpha_from_boolean()
    local _, NP = setup({ combat = true })
    NP.Cfg().alphaMode = "range"
    local sets = {}
    NP.ns_AF = nil
    local ns = _G.TorporSim
    ns.AuraFilter.HasContainers = function() return true end
    ns.AuraFilter.Acquire = function() local s = { A = _G.CreateFrame("Frame"), B = _G.CreateFrame("Frame"), S = _G.CreateFrame("Frame") }; sets[#sets + 1] = s; return s end
    ns.AuraFilter.Release = function() end
    local p = add(1)
    U.nameplate1.rangeSecret = true
    NP.Tick()
    local st = NP.State(p)
    for _, f in ipairs({ st.body, st.castBar, sets[1].A, sets[1].B, sets[1].S }) do
        assert(f._sab and rawequal(f._sab[1], Mock.SECRET), "SetAlphaFromBoolean with the secret flag")
    end
    eq(st.body._sab[2], 1); eq(st.body._sab[3], NP.Cfg().rangeAlpha)
end

function T.test_target_highlight_by_guid()
    local _, NP = setup()
    local p1, p2 = add(1), add(2)
    W.Fire("PLAYER_TARGET_CHANGED")
    eq(NP.State(p1).targetGlow:IsShown(), true); eq(NP.State(p2).targetGlow:IsShown(), false)
    U.nameplate2.guidSecret = true
    W.Fire("PLAYER_TARGET_CHANGED")
    eq(NP.State(p2).targetGlow:IsShown(), false, "secret guid: no highlight, no error")
end

function T.test_cast_not_interruptible_plain()
    local _, NP = setup()
    local p = add(1)
    U.nameplate1.cast = { name = "Shadow Bolt", notInt = true, id = 686 }
    W.Fire("UNIT_SPELLCAST_START", "nameplate1")
    local st = NP.State(p)
    eq(st.castBar:IsShown(), true); eq(st.castText:GetText(), "Shadow Bolt")
    local c = NP.Cfg().castColours
    eq(st.castBar._sbc[1], c.shield[1], "shield colour")
    U.nameplate1.cast = { name = "Frostbolt", notInt = false, id = 116 }
    W.Fire("UNIT_SPELLCAST_START", "nameplate1")
    eq(st.castBar._sbc[1], c.base[1], "regular colour")
    W.Fire("UNIT_SPELLCAST_STOP", "nameplate1")
    eq(st.castBar:IsShown(), false)
end

function T.test_forbidden_added_unloads_ours()
    local _, NP = setup()
    local p, unit = add(1)
    W.Fire("FORBIDDEN_NAME_PLATE_UNIT_ADDED", unit)
    eq(NP.UnitPlate(unit), nil, "unbound"); eq(NP.State(p).root:IsShown(), false)
    eq(p.UnitFrame:GetAlpha(), 1, "Blizzard's plate shows for the forbidden unit")
end

function T.test_breaker_restores_blizzard()
    local ns, NP = setup()
    local p = add(1)
    eq(p.UnitFrame:GetAlpha(), 0)
    for _ = 1, 3 do ns.Governor.failNext.Nameplates = true; W.Fire("UNIT_HEALTH", "nameplate1") end
    eq(p.UnitFrame:GetAlpha(), 1, "three errors: Blizzard's plates back"); eq(NP.broken, true)
    local q = add(2)
    eq(q.UnitFrame:GetAlpha(), 1, "and they stay for the session")
end

function T.test_surname_on_plate()
    local _, NP = setup()
    local p = add(3)
    eq(NP.State(p).name:GetText(), "Aldor")
    NP.Cfg().surname.enemyPlayer = true
    NP.RefreshAll()
    assert(NP.State(p).name:GetText():find("Aldor") and NP.State(p).name:GetText():find("Brightwater"))
end

function T.test_npc_colour_and_tag_seam()
    local _, NP = setup()
    NP.SetNpcColour(1234, { 1, 0, 0 }, "Pupper")
    local p = add(1)
    local st = NP.State(p)
    eq(st.colourSource, "npc"); eq(st.name:GetText(), "Pupper", "rename")
    NP.SetTagProvider(function(npc) return npc == 1234 and "12" or nil end)
    NP.RefreshAll()
    eq(st.tag:GetText(), "12"); eq(st.tag:IsShown(), true)
    U.nameplate1.guidSecret = true
    NP.RefreshAll()
    eq(st.tag:IsShown(), false, "identity secret: no tag")
end

---------------------------------------------------------------- review round 1
function T.test_cast_spell_id_is_the_ninth_return()
    local _, NP = setup()
    NP.Cfg().castSpellColours[686] = { c = { 0, 1, 0 } }
    local p = add(1)
    U.nameplate1.cast = { name = "Shadow Bolt", notInt = false, id = 686 }
    W.Fire("UNIT_SPELLCAST_START", "nameplate1")
    eq(NP.State(p).castBar._sbc[2], 1, "per-spell colour found by the 9th return")
end

function T.test_hit_and_stacking_reset_on_unbind_rebind_disable()
    local _, NP = setup()
    local p, unit = add(1)
    p._hitCleared = nil
    W.Fire("NAME_PLATE_UNIT_REMOVED", unit)
    eq(p._stack, nil, "stacking frame released on unbind"); eq(p._hitCleared, true, "hit points cleared on unbind")
    W.Fire("NAME_PLATE_UNIT_ADDED", unit)
    eq(p._stack, NP.State(p).stack)
    p._hitCleared = nil
    NP.SetKind("enemyNpc", false)
    eq(p._stack, nil, "rebound to a Blizzard plate: ours released"); eq(p._hitCleared, true)
    NP.SetKind("enemyNpc", true)
    eq(p._stack, NP.State(p).stack)
    p._hitCleared = nil
    NP.SetOn(false)
    eq(p._stack, nil, "Disable releases"); eq(p._hitCleared, true)
end

function T.test_kind_switch_in_combat_rebinds_in_place()
    local _, NP = setup()
    local p1, p3 = add(1), add(3)
    combat(true)
    NP.SetKind("enemyNpc", false)
    eq(NP.active, true, "still active")
    eq(p1.UnitFrame:GetAlpha(), 1, "that kind back to Blizzard at once")
    eq(p3.UnitFrame:GetAlpha(), 0, "other kinds stay ours")
    NP.SetKind("enemyNpc", true)
    eq(p1.UnitFrame:GetAlpha(), 0, "and back to ours")
    NP.Cfg().auras = false
    NP.SetAuras(false)
    eq(NP.active, true)
end

function T.test_secret_unit_flags_are_guarded()
    local _, NP = setup()
    local names = { "UnitIsPlayer", "UnitIsTapDenied", "UnitAffectingCombat", "UnitIsQuestBoss", "UnitNameplateShowsWidgetsOnly" }
    local secrets, asked = {}, {}
    local realSecret = _G.issecretvalue
    for _, n in ipairs(names) do local t = {}; secrets[n] = t; _G[n] = function() return t end end
    _G.issecretvalue = function(v) for n, t in pairs(secrets) do if rawequal(v, t) then asked[n] = true; return true end end return realSecret(v) end
    local p = add(1)
    eq(NP.State(p).ours, true, "a secret widgets-only flag is not true")
    eq(NP.State(p).kind, "enemyNpc", "a secret player flag counts as not a player")
    for _, n in ipairs(names) do assert(asked[n], n .. " was never checked with issecretvalue") end
end

function T.test_interrupted_hold_ignores_stop_and_nits()
    local _, NP = setup()
    local p = add(1)
    U.nameplate1.cast = { name = "Shadow Bolt", notInt = false, id = 686 }
    W.Fire("UNIT_SPELLCAST_START", "nameplate1")
    W.Fire("UNIT_SPELLCAST_INTERRUPTED", "nameplate1")
    W.Fire("UNIT_SPELLCAST_STOP", "nameplate1")
    eq(NP.State(p).castBar:IsShown(), true, "the interrupted flash holds through STOP")
    eq(NP.State(p).castText:GetText(), "Interrupted")
    eq(NP.SetCVar("notANameplateCVar", "1"), false, "only listed CVars")
    assert(rawequal(NP.DisplayName(Mock.SECRET, "x", true), Mock.SECRET), "secret first name returned unchanged")
    -- Blizzard setting its alpha back is undone
    p.UnitFrame:SetAlpha(1)
    eq(p.UnitFrame:GetAlpha(), 0, "SetAlpha post-hook")
end

---------------------------------------------------------------- review round 2
function T.test_release_in_combat_retries_after_regen()
    local _, NP = setup()
    local p = add(1)
    local st = NP.State(p)
    combat(true)
    p._canHit = false; p._hitCleared = nil
    NP.SetKind("enemyNpc", false)
    eq(p._stack, st.stack, "stacking still ours: not changeable in combat")
    eq(p._hitCleared, nil)
    p._canHit = true
    combat(false)
    eq(p._stack, nil, "released after combat"); eq(p._hitCleared, true)
end

function T.test_alpha_hook_checks_secret_argument()
    local _, NP = setup()
    local p = add(1)
    local sec, asked = {}, false
    local real = _G.issecretvalue
    _G.issecretvalue = function(v) if rawequal(v, sec) then asked = true; return true end return real(v) end
    p.UnitFrame:SetAlpha(sec)
    assert(asked, "the hook asked issecretvalue before comparing")
end

---------------------------------------------------------------- review round 3
function T.test_release_sweep_runs_with_breaker_open()
    local ns, NP = setup()
    local p = add(1)
    combat(true)
    p._canHit = false; p._hitCleared = nil
    for _ = 1, 3 do ns.Governor.failNext.Nameplates = true; W.Fire("UNIT_HEALTH", "nameplate1") end
    eq(NP.broken, true); eq(p.UnitFrame:GetAlpha(), 1)
    eq(p._stack ~= nil, true, "stacking not released in combat")
    p._canHit = true
    combat(false)
    eq(p._stack, nil, "swept at regen although the breaker is open"); eq(p._hitCleared, true)
end

function T.test_no_stacking_frame_set_in_combat()
    local _, NP = setup()
    local p = newPlate(1)
    combat(true)
    W.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    eq(p._stack, nil, "not set in combat")
    eq(NP.State(p).stackSet, nil)
end

---------------------------------------------------------------- settings + John
function T.test_settings_rows_and_tools()
    local ns, NP = setup()
    local parent = W.CreateFrame("Frame", nil, _G.UIParent)
    local h = NP.SettingsRows(parent, -10)
    assert(tonumber(h) and h > 0)
    assert(_G.TorporSimOptNP_on and _G.TorporSimOptNP_enemyNpc, "master + per-kind boxes")
    for _, n in ipairs({ "status", "set_on", "set_kind", "set_threat_colours", "set_execute", "set_alpha_mode", "set_npc_colour", "clear_npc_colour" }) do
        assert(ns.Tools.reg["nameplates." .. n], n)
    end
    assert(ns.Tools.reg["nameplates.status"].kind == "read")
    ns.Tools.reg["nameplates.set_execute"].run({ low = 25 }); eq(NP.Cfg().execute, 25)
    ns.Tools.reg["nameplates.set_npc_colour"].run({ npc = 99, hex = "FF0000" }); eq(NP.Cfg().npcColours[99].c[1], 1)
    ns.Tools.reg["nameplates.clear_npc_colour"].run({ npc = 99 }); eq(NP.Cfg().npcColours[99], nil)
end

-- the fake client leaks into _G (UnitIsUnit, C_NamePlate, ...): put every global back after each test
for name, fn in pairs(T) do
    if type(fn) == "function" and name:find("^test_") then
        T[name] = function()
            local snap = {}
            for k, v in pairs(_G) do snap[k] = v end
            local ok, err = pcall(fn)
            for k in pairs(_G) do if snap[k] == nil then _G[k] = nil end end
            for k, v in pairs(snap) do _G[k] = v end
            if not ok then error(err, 0) end
        end
    end
end

return T
