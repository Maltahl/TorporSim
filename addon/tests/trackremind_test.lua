-- ClassHelp.lua tracking reminder (F206, spec naowh-tracking-reminder.md s9): fake minimap tracking, spellbook, auras, combat.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local st
local function obj()
    local f = { shown = true, attr = {}, ev = {}, scripts = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:Show() if st.combat then st.combatVis = st.combatVis + 1 end; self.shown = true end
    function f:Hide() if st.combat then st.combatVis = st.combatVis + 1 end; self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetAttribute(k, v) st.attrWrites = st.attrWrites + 1; self.attr[k] = v end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:HookScript(n, fn) self.scripts[n] = fn end
    function f:CreateTexture() return obj() end
    return f
end
local function setup(o)
    Mock.reset()
    st = { attrWrites = 0, combatVis = 0, set = {}, combat = false, secret = false, auras = {}, form = 0, dead = false, taxi = false, inst = false }
    for k, v in pairs(o or {}) do st[k] = v end
    st.slots = st.slots or {}
    _G.UnitClass = function() return st.className or "Hunter", st.class or "HUNTER" end
    _G.UnitRace = function() return st.race or "Human", st.race or "Human" end
    _G.C_Minimap = {
        GetNumTrackingTypes = function() return #st.slots end,
        GetTrackingInfo = function(i)
            local s = st.slots[i]
            if st.tuple then return s.name, 1, s.active, "spell", nil, s.spellID end
            return { name = s.name, texture = 1, active = s.active, type = "spell", spellID = s.spellID }
        end,
        SetTracking = function(i, on) st.set[#st.set + 1] = { i, on }; st.slots[i].active = on end,
    }
    _G.C_SpellBook = { IsSpellKnown = function(id) return st.known[id] or false end }
    _G.C_UnitAuras = { GetPlayerAuraBySpellID = function(id) if st.auras[id] then return { spellId = id } end end }
    _G.C_Secrets = { ShouldAurasBeSecret = function() return st.secret end }
    _G.GetShapeshiftFormID = function() return st.form end
    _G.InCombatLockdown = function() return st.combat end
    _G.UnitIsDeadOrGhost = function() return st.dead end
    _G.UnitOnTaxi = function() return st.taxi end
    _G.HasFullControl = function() return true end
    _G.IsInInstance = function() return st.inst, st.inst and "party" or "none" end
    _G.CreateFrame = function() return obj() end
    _G.UIParent, _G.Minimap = obj(), obj()
    _G.C_Spell = { GetSpellTexture = function() return 1 end, GetSpellName = function(id) return "Spell" .. id end }
    _G.TorporSimCharDB = { trackRemind = { on = true } }
    local ns = Mock.load("ClassHelp")
    return ns.ClassHelp.Track
end
local function ids(list) local o = {} for _, c in ipairs(list) do o[#o + 1] = c.id end table.sort(o) return table.concat(o, ",") end

function T.test_known_inactive_shown()
    local TR = setup({ known = { [1494] = true, [19883] = true }, slots = { { name = "Track Beasts", spellID = 1494, active = false } } })
    assert(ids(TR.Shown()) == "1494,19883")
end

function T.test_active_hidden()
    local TR = setup({ known = { [2481] = true }, race = "Dwarf", class = "WARRIOR", slots = { { name = "Find Treasure", spellID = 2481, active = true } } })
    assert(#TR.Shown() == 0)
end

function T.test_class_hidden_while_gathering_active()
    local TR = setup({ known = { [1494] = true, [2580] = true }, slots = { { spellID = 2580, active = true }, { spellID = 1494, active = false } } })
    assert(#TR.Shown() == 0, "one tracking at a time: gathering on hides class icons")
end

function T.test_racial_independent()
    local TR = setup({ known = { [1494] = true, [2481] = true }, race = "Dwarf", slots = { { spellID = 1494, active = true }, { spellID = 2481, active = false } } })
    assert(ids(TR.Shown()) == "2481")
end

function T.test_druid_only_in_cat()
    local TR = setup({ class = "DRUID", known = { [5225] = true }, slots = { { spellID = 5225, active = false } } })
    assert(#TR.Shown() == 0)
    st.form = 1
    assert(ids(TR.Shown()) == "5225")
end

function T.test_click_up_only_sets_tracking_once()
    local TR = setup({ known = { [1494] = true }, slots = { { spellID = 1494, active = false } } })
    TR.Refresh()
    local b = TR.buttons[1]
    assert(b and b.spell == 1494)
    TR.OnClick(b, "LeftButton", true) -- down
    TR.OnClick(b, "LeftButton", false) -- up
    assert(#st.set == 1 and st.set[1][1] == 1 and st.set[1][2] == true)
end

function T.test_slotless_uses_secure_cast_attrs_out_of_combat()
    local TR = setup({ class = "PALADIN", known = { [5502] = true }, slots = {} })
    TR.Refresh()
    local b = TR.buttons[1]
    assert(b.attr.type1 == "spell" and b.attr.spell1 == 5502)
end

function T.test_combat_hides_and_defers()
    local TR = setup({ known = { [1494] = true }, slots = { { spellID = 1494, active = false } } })
    TR.Refresh()
    assert(TR.row.shown)
    st.combat = true
    TR.OnEvent("PLAYER_REGEN_DISABLED")
    assert(not TR.row.shown)
    local w = st.attrWrites
    st.known[19883] = true
    TR.OnEvent("SPELLS_CHANGED")
    assert(st.attrWrites == w, "no secure attribute in combat")
    st.combat = false
    TR.OnEvent("PLAYER_REGEN_ENABLED")
    assert(TR.row.shown and #TR.Shown() == 2)
end

-- the row is the parent of secure buttons, so it is protected too: no Show/Hide on it in combat (ADDON_ACTION_BLOCKED)
function T.test_no_show_hide_in_combat_after_pull()
    local TR = setup({ known = { [1494] = true }, slots = { { spellID = 1494, active = false } } })
    TR.Refresh()
    TR.OnEvent("PLAYER_REGEN_DISABLED") -- fires just before lockdown
    st.combat = true
    for _, e in ipairs({ "SPELLS_CHANGED", "MINIMAP_UPDATE_TRACKING", "PLAYER_DEAD", "ZONE_CHANGED_NEW_AREA" }) do TR.OnEvent(e) end
    TR.Apply()
    assert(st.combatVis == 0, "show/hide calls on the protected row in combat: " .. st.combatVis)
    st.combat = false
    TR.OnEvent("PLAYER_REGEN_ENABLED")
    assert(TR.row.shown)
end

function T.test_secret_auras_keep_last_state()
    local TR = setup({ class = "WARLOCK", known = { [5500] = true }, slots = {}, auras = { [5500] = true } })
    assert(#TR.Shown() == 0)
    st.secret = true; st.auras = {}
    assert(#TR.Shown() == 0, "secret period keeps the last known state")
    st.secret = false
    assert(ids(TR.Shown()) == "5500")
end

function T.test_snooze_until_zone_change()
    local TR = setup({ known = { [1494] = true }, slots = { { spellID = 1494, active = false } } })
    TR.Refresh()
    TR.OnClick(TR.buttons[1], "RightButton", false)
    assert(not TR.row.shown)
    TR.OnEvent("UNIT_AURA")
    assert(not TR.row.shown)
    TR.OnEvent("ZONE_CHANGED_NEW_AREA")
    assert(TR.row.shown)
end

function T.test_dead_taxi_instance_hidden()
    local TR = setup({ known = { [1494] = true }, slots = { { spellID = 1494, active = false } } })
    st.dead = true; TR.Refresh(); assert(not TR.row.shown)
    st.dead = false; st.taxi = true; TR.Refresh(); assert(not TR.row.shown)
    st.taxi = false; st.inst = true; TR.Refresh(); assert(not TR.row.shown)
    _G.TorporSimCharDB.trackRemind.inside_instances = true; TR.Refresh(); assert(TR.row.shown)
end

function T.test_tracking_info_tuple_fallback()
    local TR = setup({ tuple = true, known = { [1494] = true }, slots = { { name = "Track Beasts", spellID = 1494, active = true } } })
    assert(#TR.Shown() == 0)
end

function T.test_off_registers_nothing()
    local TR = setup({ known = { [1494] = true } })
    _G.TorporSimCharDB.trackRemind.on = false
    TR.Apply()
    assert(not TR.events or not next(TR.events.ev))
end

function T.test_player_switch_off_one_spell()
    local TR = setup({ known = { [1494] = true, [19883] = true }, slots = {} })
    _G.TorporSimCharDB.trackRemind.off = { [19883] = true }
    assert(ids(TR.Shown()) == "1494")
end

return Mock.sandbox(T)
