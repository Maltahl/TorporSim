-- Blessings.lua (F195, spec naowh-blessings.md s10): fake roster, auras, secure attributes, addon messages, clock.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local st
local function obj()
    local f = { shown = true, attr = {}, ev = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:SetAttribute(k, v) st.attrWrites = st.attrWrites + 1; self.attr[k] = v end
    function f:GetAttribute(k) return self.attr[k] end
    function f:Show() if st.combat then st.combatVis = st.combatVis + 1 end; self.shown = true end
    function f:Hide() if st.combat then st.combatVis = st.combatVis + 1 end; self.shown = false end
    function f:IsShown() return self.shown end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:SetScript(n, fn) self[n] = fn end
    function f:HookScript(n, fn) self[n] = fn end
    function f:CreateTexture() return obj() end
    function f:CreateFontString() local t = obj(); function t:SetText(s) self.text = s end; return t end
    return f
end
-- members: { unit, name, class, guid, auras = { [spellId] = secondsLeft }, dead, offline, far, role }
local function setup(members, o)
    Mock.reset({ name = "Ardent" })
    st = { attrWrites = 0, combatVis = 0, frames = 0, clock = 1000, combat = false, secret = false, sent = {}, inst = "none", symbols = 5 }
    for k, v in pairs(o or {}) do st[k] = v end
    local by = {}
    for _, m in ipairs(members) do by[m.unit] = m end
    st.by = by
    _G.GetTime = function() return st.clock end
    _G.IsInRaid = function() return true end
    _G.IsInGroup = function() return true end
    _G.GetNumGroupMembers = function() return #members end
    _G.UnitName = function(u) local m = by[u] or (u == "player" and by.raid1); if m then return m.name end end
    _G.UnitGUID = function(u) local m = by[u] or (u == "player" and by.raid1); return m and m.guid end
    _G.UnitClass = function(u) local m = by[u] or (u == "player" and by.raid1); if m then return m.class, m.class end end
    _G.UnitIsUnit = function(a, b) return a == b or ((a == "player" or b == "player") and (a == "raid1" or b == "raid1")) end
    _G.UnitIsDeadOrGhost = function(u) return by[u] and by[u].dead or false end
    _G.UnitIsConnected = function(u) return not (by[u] and by[u].offline) end
    _G.UnitGroupRolesAssigned = function(u) return by[u] and by[u].role or "NONE" end
    _G.UnitIsGroupLeader = function(u) return by[u] and by[u].leader or false end
    _G.UnitIsGroupAssistant = function(u) return by[u] and by[u].assist or false end
    _G.InCombatLockdown = function() return st.combat end
    _G.IsInInstance = function() return st.inst ~= "none", st.inst end
    _G.C_Secrets = { ShouldAurasBeSecret = function() return st.secret end }
    _G.C_UnitAuras = { GetAuraDataByIndex = function(u, i)
        if st.secret then error("aura access refused") end
        local m = by[u]
        if not m then return nil end
        local k = 0
        for id, left in pairs(m.auras or {}) do k = k + 1; if k == i then return { spellId = id, expirationTime = st.clock + left } end end
    end }
    _G.C_Spell = { IsSpellInRange = function(_, u) return not (by[u] and by[u].far) end, GetSpellTexture = function() return 1 end }
    _G.C_SpellBook = { IsSpellKnown = function(id) return id ~= 1213408 end }
    _G.C_Item = { GetItemCount = function() return st.symbols end }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end, RegisterAddonMessagePrefix = function() end,
        SendAddonMessage = function(_, text) st.sent[#st.sent + 1] = text; return 0 end }
    _G.CreateFrame = function() if st.combat then st.frames = st.frames + 1 end; return obj() end
    _G.UIParent = obj()
    _G.C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
    _G.TorporSimCharDB = { bless = o and o.cfg or { on = true, plan = { WARRIOR = "might", MAGE = "wisdom", PRIEST = "wisdom" } } }
    local ns = Mock.load("Export", "RaidHelp", "Blessings")
    return ns.Blessings, ns
end
local PAL = { unit = "raid1", name = "Ardent", class = "PALADIN", guid = "P-1" }
local function warriors(n, extra)
    local l = { PAL }
    for i = 1, n do l[#l + 1] = { unit = "raid" .. (i + 1), name = "War" .. i, class = "WARRIOR", guid = "W-" .. i, auras = {} } end
    for _, e in ipairs(extra or {}) do l[#l + 1] = e end
    return l
end

function T.test_three_families_only()
    local B = setup({ PAL }, { cfg = { on = true, plan = { WARRIOR = "light", MAGE = "salvation", PRIEST = "wisdom" }, players = { ["X-1"] = "sanctuary" } } })
    B.Cfg()
    local c = _G.TorporSimCharDB.bless
    assert(c.plan.WARRIOR == nil and c.plan.MAGE == nil and c.plan.PRIEST == "wisdom" and c.players["X-1"] == nil)
end

function T.test_greater_only_when_class_uniform()
    local B = setup(warriors(3))
    B.Scan()
    assert(B.CastFor("WARRIOR").greater == true, "all three warriors down for Might: Greater")
    _G.TorporSimCharDB.bless.players = { ["W-2"] = "kings" }
    B.Scan()
    assert(B.CastFor("WARRIOR").greater == false, "one personal choice: single")
end

function T.test_greater_needs_symbol()
    local B = setup(warriors(2), { symbols = 0 })
    B.Scan()
    assert(B.CastFor("WARRIOR").greater == false)
end

function T.test_queue_order()
    local l = warriors(5)
    l[2].auras = { [19838] = 1200 } -- Might, plenty left
    l[3].auras = { [19838] = 120 }  -- running out
    l[4].auras = {}                 -- missing
    l[5].dead = true
    l[6].offline = true
    local B = setup(l)
    B.Scan()
    local q = B.Queue("WARRIOR")
    assert(#q == 3, "dead and offline skipped, got " .. #q)
    assert(q[1].guid == "W-3" and q[2].guid == "W-2" and q[3].guid == "W-1", q[1].guid .. q[2].guid .. q[3].guid)
    assert(B.Colour("WARRIOR") == "red" and B.Due("WARRIOR") == 2)
end

function T.test_unknown_not_missing()
    local l = warriors(2)
    l[2].auras = { [19838] = 1200 }; l[3].auras = { [19838] = 1200 }
    local B = setup(l)
    B.Scan()
    assert(B.Colour("WARRIOR") == "plain")
    st.secret = true
    B.Scan()
    assert(B.State(l[2]).state ~= "missing", "unknown is never missing")
    assert(B.Colour("WARRIOR") == "plain", "colour kept")
end

function T.test_combat_memory_repaint()
    local l = warriors(1)
    l[2].auras = { [19838] = 60 }
    local B = setup(l)
    B.Scan()
    B.Paint()
    assert(B.Colour("WARRIOR") == "yellow")
    st.combat = true; st.secret = true
    local w = st.attrWrites
    st.clock = st.clock + 61
    B.Tick()
    assert(B.Colour("WARRIOR") == "red", "remembered expiry passed")
    assert(st.attrWrites == w, "0 attribute writes in combat")
end

-- the bar is the parent of secure buttons (so protected itself): in combat no Show/Hide and no new secure button
function T.test_combat_paint_never_touches_protected_frames()
    local l = warriors(1)
    local B = setup(l)
    B.Scan(); B.Paint()
    st.combat = true; st.secret = true
    l[#l + 1] = { unit = "raid3", name = "Mag", class = "MAGE", guid = "M-1", auras = {} } -- a mage joins mid-fight
    st.by.raid3 = l[#l]
    B.Tick()
    B.OnClick("WARRIOR", false); B.OnSpellcast("UNIT_SPELLCAST_SENT"); B.OnSpellcast("UNIT_SPELLCAST_SUCCEEDED")
    _G.TorporSimCharDB.bless.on = false; B.Paint()
    assert(st.combatVis == 0, "show/hide on protected frames in combat: " .. st.combatVis)
    assert(st.frames == 0 and not B.buttons.MAGE, "no secure button made in combat")
    st.combat = false; st.secret = false; _G.TorporSimCharDB.bless.on = true
    B.OnEvent("PLAYER_REGEN_ENABLED")
    assert(B.buttons.MAGE and B.bar.shown, "built after combat")
end

function T.test_claim_by_click_when_payload_secret()
    local l = warriors(1)
    local B = setup(l)
    B.Scan()
    B.OnClick("WARRIOR", false)
    st.secret = true
    st.clock = st.clock + 0.2
    B.OnSpellcast("UNIT_SPELLCAST_SENT", Mock.SECRET)
    B.OnSpellcast("UNIT_SPELLCAST_SUCCEEDED", Mock.SECRET)
    local s = B.State(l[2])
    assert(s.state == "present" and math.abs(s.left - 3600) < 1, tostring(s.state) .. " " .. tostring(s.left))
end

function T.test_claim_expires_after_spell_queue_window()
    local l = warriors(1)
    local B = setup(l)
    B.Scan()
    B.OnClick("WARRIOR", false)
    st.secret = true
    st.clock = st.clock + 0.5
    B.OnSpellcast("UNIT_SPELLCAST_SENT"); B.OnSpellcast("UNIT_SPELLCAST_SUCCEEDED")
    assert(B.State(l[2]).state ~= "present")
end

function T.test_double_postclick_ignored()
    local B = setup(warriors(1))
    B.Scan()
    assert(B.OnClick("WARRIOR", false) == true)
    st.clock = st.clock + 0.1
    assert(B.OnClick("WARRIOR", false) == false, "press and release: one claim")
end

function T.test_combat_send_queued()
    local B = setup({ PAL }, { combat = true })
    B.SetPlan("WARRIOR", "kings")
    assert(#st.sent == 0)
    st.combat = false
    B.OnEvent("PLAYER_REGEN_ENABLED")
    assert(#st.sent == 1, "exactly one send after combat, got " .. #st.sent)
end

function T.test_member_cannot_edit_other()
    local other = { unit = "raid2", name = "Glyn", class = "PALADIN", guid = "P-2" }
    local B, ns = setup({ PAL, other })
    local msg = B.Encode({ PRIEST = "kings" }, nil, "P-1") -- Glyn sets a plan for me
    ns.RaidHelp.Lane.handlers.B("Glyn", msg)
    assert(_G.TorporSimCharDB.bless.plan.PRIEST == "wisdom", "ignored")
    _G.TorporSimCharDB.bless.free = true
    ns.RaidHelp.Lane.handlers.B("Glyn", msg)
    assert(_G.TorporSimCharDB.bless.plan.PRIEST == "kings", "free assignment: accepted")
end

function T.test_other_paladin_plan_stored()
    local other = { unit = "raid2", name = "Glyn", class = "PALADIN", guid = "P-2" }
    local B, ns = setup({ PAL, other })
    ns.RaidHelp.Lane.handlers.B("Glyn Ashford", B.Encode({ ROGUE = "might", MAGE = "kings" }, "devotion", "P-2"))
    local p = B.Plans()["P-2"]
    assert(p and p.plan.ROGUE == "might" and p.plan.MAGE == "kings" and p.aura == "devotion")
    ns.RaidHelp.Lane.handlers.B("Stranger", B.Encode({ ROGUE = "kings" }, nil, "P-9"))
    assert(not B.Plans()["P-9"], "not a group paladin")
end

function T.test_sender_full_name_matches_first_name_unit()
    local other = { unit = "raid2", name = "Glyn", class = "PALADIN", guid = "P-2" }
    local _, ns = setup({ PAL, other })
    assert(ns.RaidHelp.UnitOf("Glyn Ashford") == "raid2")
    assert(ns.RaidHelp.UnitOf("Glyn-Ashford") == "raid2")
end

function T.test_duplicate_first_name_skipped()
    local l = { PAL, { unit = "raid2", name = "Bob", class = "WARRIOR", guid = "W-1", auras = {} }, { unit = "raid3", name = "Bob", class = "WARRIOR", guid = "W-2", auras = {} },
        { unit = "raid4", name = "Cid", class = "WARRIOR", guid = "W-3", auras = {} } }
    local B = setup(l)
    B.Scan()
    local q = B.Queue("WARRIOR")
    assert(#q == 1 and q[1].guid == "W-3")
end

function T.test_bg_memory_only()
    local l = warriors(1)
    l[2].auras = { [19838] = 1200 } -- auras of others are hidden in battlegrounds
    local B = setup(l, { inst = "pvp" })
    B.Scan()
    assert(B.State(l[2]).state == "missing", "whoever we did not bless reads as missing")
    B.OnClick("WARRIOR", false)
    B.OnSpellcast("UNIT_SPELLCAST_SENT"); B.OnSpellcast("UNIT_SPELLCAST_SUCCEEDED")
    assert(B.State(l[2]).state == "present")
    l[2].dead = true
    B.OnEvent("UNIT_HEALTH", "raid2")
    assert(B.State(l[2]).state == "missing", "a death forgets it")
end

function T.test_health_of_strangers_costs_nothing()
    local B = setup(warriors(1), { inst = "pvp" })
    local n, ii = 0, _G.IsInInstance
    _G.IsInInstance = function(...) n = n + 1; return ii(...) end
    for _, u in ipairs({ "nameplate3", "target", "mouseover", "arena1" }) do B.OnEvent("UNIT_HEALTH", u) end
    _G.IsInInstance = ii
    assert(n == 0, "UNIT_HEALTH of a unit outside the group: no instance check, " .. n .. " calls")
end

function T.test_rescan_throttle()
    local B = setup(warriors(2))
    local n = 0
    local scan = B.Scan
    B.Scan = function() n = n + 1; return scan() end
    for i = 1, 50 do st.clock = 1000 + i * 0.019; B.OnEvent("UNIT_AURA") end
    assert(n == 1, "50 UNIT_AURA in 1 s -> 1 rescan, got " .. n)
    st.clock = 1002
    B.OnClick("WARRIOR", false); B.OnSpellcast("UNIT_SPELLCAST_SENT"); B.OnSpellcast("UNIT_SPELLCAST_SUCCEEDED")
    n = 0
    st.clock = 1002.1; B.OnEvent("UNIT_AURA"); B.OnEvent("UNIT_AURA")
    st.clock = 1002.2; B.OnEvent("UNIT_AURA")
    assert(n == 2, "one per frame within 1 s of my cast, got " .. n)
end

function T.test_button_attributes_target_next_member()
    local l = warriors(2)
    l[3].auras = { [19838] = 1200 }
    local B = setup(l, { symbols = 0 })
    B.Scan()
    B.Paint()
    local b = B.buttons.WARRIOR
    assert(b and b.attr.unit1 == "raid2" and b.attr.spell1 == 25291, "highest single rank on the most needy member")
    assert(b.attr["shift-unit1"] == "raid2" and b.attr["shift-spell1"] == 25291, "shift: always the single")
end

function T.test_auto_assign()
    local other = { unit = "raid2", name = "Glyn", class = "PALADIN", guid = "P-2" }
    local B = setup({ PAL, other })
    local a = B.AutoAssign({ ["P-1"] = { might = true, wisdom = true, kings = true }, ["P-2"] = { might = true, wisdom = true } })
    assert(a["P-2"].MAGE == "wisdom", "the paladin who knows fewest picks first")
    assert(a["P-1"].MAGE == "kings", "the next wish goes to the next free paladin")
    assert(a["P-2"].WARRIOR == "might" and a["P-1"].WARRIOR == "kings")
end

return Mock.sandbox(T)
