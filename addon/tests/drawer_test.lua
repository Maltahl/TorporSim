-- ClassHelp.lua drawer strip (F179, spec naowh-combat-small.md s A): totems, portals, poisons, food/water, engineering items as
-- secure buttons built and refilled out of combat only. Fake bags, spellbook, combat.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local st
local function obj(name)
    local f = { shown = true, attr = {}, ev = {}, scripts = {}, name = name, alpha = 1 }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:Show() if st.combat then st.combatVis = st.combatVis + 1 end; self.shown = true end
    function f:Hide() if st.combat then st.combatVis = st.combatVis + 1 end; self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetAttribute(k, v) st.attrWrites = st.attrWrites + 1; self.attr[k] = v end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:HookScript(n, fn) self.scripts[n] = fn end
    function f:SetAlpha(a) self.alpha = a end
    function f:CreateTexture() return obj() end
    function f:CreateFontString() return obj() end
    return f
end
local function setup(o)
    Mock.reset()
    st = { attrWrites = 0, combatVis = 0, combat = false, known = {}, bags = {}, class = "SHAMAN", made = {}, level = 60 }
    for k, v in pairs(o or {}) do st[k] = v end
    _G.UnitClass = function() return st.class, st.class end
    _G.UnitLevel = function() return st.level end
    _G.InCombatLockdown = function() return st.combat end
    _G.CreateFrame = function(_, name) local f = obj(name); if name then st.made[name] = (st.made[name] or 0) + 1; _G[name] = f end; return f end
    _G.UIParent, _G.Minimap = obj(), obj()
    _G.C_SpellBook = { IsSpellKnown = function(id) return st.known[id] or false end }
    _G.C_Spell = { GetSpellTexture = function() return 1 end, GetSpellName = function(id) return "Spell" .. id end }
    _G.C_Item = { GetItemCount = function(id) return st.bags[id] or 0 end, GetItemIconByID = function() return 2 end,
        GetItemNameByID = function(id) return "Item" .. id end }
    _G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
    _G.TorporSimCharDB = { drawer = { on = true } }
    _G.TorporSimDB = nil
    local ns = Mock.load("Json", "Settings", "Tools", "ClassHelp")
    return ns, ns.ClassHelp.Drawer
end
local function keys(list) local o = {} for _, e in ipairs(list) do o[#o + 1] = e.key end return table.concat(o, ",") end
local function group(D, k) for _, g in ipairs(D.Build()) do if g.key == k then return g end end end

function T.test_off_by_default_builds_nothing()
    local _, D = setup()
    _G.TorporSimCharDB = {}
    assert(D.Cfg().on == false)
    D.Refresh()
    assert(not D.strip, "no frame while off")
end

function T.test_shaman_totems_known_only()
    local _, D = setup({ known = { [3599] = true, [8143] = true } })
    local g = group(D, "totems")
    assert(g and keys(g.entries) == "spell:3599,spell:8143", keys(g and g.entries or {}))
    assert(not group(D, "portals") and not group(D, "poisons"), "other classes' groups stay away")
end

function T.test_mage_portals_and_no_totems()
    local _, D = setup({ class = "MAGE", known = { [3561] = true, [10059] = true, [3599] = true } })
    assert(keys(group(D, "portals").entries) == "spell:3561,spell:10059")
    assert(not group(D, "totems"))
end

function T.test_poison_ladder_shows_best_carried_rank()
    local _, D = setup({ class = "ROGUE", bags = { [6947] = 5, [6949] = 3, [2892] = 0 } })
    local g = group(D, "poisons")
    assert(g and #g.entries == 1, "one entry per ladder, none for a poison not carried")
    assert(g.entries[1].id == 6949 and g.entries[1].count == 3, "highest carried rank")
end

function T.test_poison_buttons_apply_to_hand()
    local _, D = setup({ class = "ROGUE", bags = { [6947] = 5 } })
    D.Refresh()
    local b = _G.TorporSimDrawerBtn1
    assert(b.attr.type1 == "macro" and b.attr.macrotext1:find("/use item:6947", 1, true) and b.attr.macrotext1:find("/use 16", 1, true))
    assert(b.attr.type2 == "macro" and b.attr.macrotext2:find("/use 17", 1, true), "right click: off hand")
end

function T.test_food_and_water_from_best_pick()
    local ns, D = setup({ bags = { [8932] = 20, [8766] = 10 } })
    ns.Macros = { Pick = function(kind) if kind == "food" then return { 8932, 8766 } end return {} end }
    local g = group(D, "food")
    assert(g and keys(g.entries) == "item:8932,item:8766", keys(g and g.entries or {}))
    ns.Macros = { Pick = function() return {} end }
    assert(not group(D, "food"), "nothing carried: no group")
end

function T.test_engineering_user_ids_hidden_when_out()
    local _, D = setup({ bags = { [4000] = 2 } })
    assert(D.AddItem(4000) and D.AddItem(4001))
    assert(not D.AddItem(0) and not D.AddItem(1.5) and not D.AddItem("x"), "ids only")
    assert(not D.AddItem(4000), "no duplicates")
    local g = group(D, "gadgets")
    assert(keys(g.entries) == "item:4000", "4001 is not carried")
    assert(D.RemoveItem(4000) and not group(D, "gadgets"))
end

function T.test_secure_attributes_out_of_combat()
    local _, D = setup({ known = { [3599] = true }, bags = {} })
    D.Refresh()
    local b = _G.TorporSimDrawerBtn1
    assert(b.attr.type == "spell" and b.attr.spell == "Spell3599", "cast by name: highest rank")
    local _, D2 = setup({ class = "MAGE", known = { [3561] = true } })
    D2.AddItem(5)
    st.bags[5] = 1
    D2.Refresh()
    local seen = false
    for i = 1, 4 do local x = _G["TorporSimDrawerBtn" .. i]; if x and x.attr.type == "item" and x.attr.item == "item:5" then seen = true end end
    assert(seen, "item button uses item:id")
end

function T.test_nothing_written_in_combat_then_after()
    local _, D = setup({ known = { [3599] = true } })
    D.Refresh()
    st.attrWrites, st.combatVis = 0, 0
    st.known[8143] = true
    st.combat = true
    D.Refresh()
    assert(st.attrWrites == 0 and st.combatVis == 0 and D.pending, "frozen in combat, rebuild pending")
    st.combat = false
    D.OnEvent("PLAYER_REGEN_ENABLED")
    assert(not D.pending and _G.TorporSimDrawerBtn2, "refilled after combat")
end

function T.test_named_button_reused()
    local _, D = setup({ known = { [3599] = true, [8143] = true } })
    D.Refresh()
    local first = _G.TorporSimDrawerBtn2
    st.known[3599] = nil -- the first entry goes: the button for the other must not move to a new frame
    D.Refresh()
    D.Refresh()
    assert(st.made.TorporSimDrawerBtn1 == 1 and st.made.TorporSimDrawerBtn2 == 1, "frames are never re-created")
    assert(_G.TorporSimDrawerBtn2 == first)
end

function T.test_out_of_stock_fades_in_combat_leaves_after()
    local _, D = setup({ class = "ROGUE", bags = { [6947] = 2 } })
    D.Refresh()
    local b = _G.TorporSimDrawerBtn1
    assert(b.alpha == 1)
    st.bags[6947] = 0
    st.combat = true
    D.Update()
    assert(b.alpha < 1 and b.shown, "fades, stays")
    st.combat = false
    D.OnEvent("PLAYER_REGEN_ENABLED")
    assert(not b.shown, "gone after combat")
end

function T.test_flyout_toggle_not_in_combat()
    local _, D = setup({ known = { [3599] = true } })
    D.Refresh()
    assert(D.Toggle("totems") == true and D.open == "totems")
    st.combat = true
    assert(D.Toggle("totems") == false and D.open == "totems", "no show/hide of a protected flyout in combat")
end

function T.test_tools_registered()
    local ns, D = setup({ class = "ROGUE", bags = { [6947] = 4 } })
    D.RegisterTools()
    local TL = ns.Tools
    local r = TL.Call("drawer.state", {})
    assert(r.ok and r.r.on == true and r.r.groups.poisons == 1, tostring(r.err))
    assert(TL.Call("drawer.add_item", { item = 4000 }).ok)
    assert(not TL.Call("drawer.add_item", { item = -1 }).ok)
    local p = TL.Call("drawer.toggle", {})
    assert(p.ok and TL.Prepared()[1].name == "drawer.toggle", "toggle is a prepared button")
    TL.Prepared()[1].click()
    assert(D.Cfg().on == false)
    st.combat = true
    assert(not TL.Call("drawer.add_item", { item = 4002 }).ok, "actions never in combat")
end

function T.test_off_in_combat_still_hides_after_combat()
    local _, D = setup({ known = { [3599] = true } })
    D.Apply()
    D.Refresh()
    st.combat = true
    D.Cfg().on = false
    D.Apply()
    assert(D.pending and D.events.ev.PLAYER_REGEN_ENABLED, "the regen event stays until the rebuild ran")
    st.combat = false
    D.events.scripts.OnEvent(D.events, "PLAYER_REGEN_ENABLED")
    assert(D.strip.shown == false, "strip hidden after combat")
    assert(not D.events.ev.PLAYER_REGEN_ENABLED and not D.events.ev.BAG_UPDATE_DELAYED, "events gone once settled")
end

function T.test_arrange_knows_the_drawer_part()
    Mock.reset()
    local ns = Mock.load("Arrange")
    assert(ns.Arrange.parts.drawer and ns.Arrange.parts.drawer.mod == "ClassHelp")
    local found = false
    for _, k in ipairs(ns.Arrange.ORDER) do if k == "drawer" then found = true end end
    assert(found)
end

function T.test_extra_trimmed_to_numeric_ids()
    local _, D = setup()
    local l = {}
    for i = 1, 20 do l[i] = 4000 + i end
    l[3] = "junk"
    _G.TorporSimCharDB.drawer.extra = l
    local e = D.Cfg().extra
    assert(#e == D.MAX_EXTRA)
    for _, v in ipairs(e) do assert(type(v) == "number") end
end

-- the fakes above must not leak into later test files (guide_test reads C_Item before GetItemCount)
for name, f in pairs(T) do
    T[name] = function()
        local ok, err = pcall(f)
        for _, k in ipairs({ "C_SpellBook", "C_Spell", "C_Item", "C_Container", "UnitClass", "UnitLevel", "InCombatLockdown" }) do _G[k] = nil end
        assert(ok, err)
    end
end

return T
