-- Tooltip.lua: the one item-tooltip collector (spec wow-forever-cleanroom/specs/tooltip-budget.md §6): compact 3 lines by default,
-- Alt shows everything, rebuild on the key, one block per build, comparison/forbidden/secret tooltips skipped, providers isolated.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function data()
    return {
        meta = { build = "x" },
        inst = {
            { n = "Scarlet Monastery - Armory", lv = "32-42", b = { { n = "Herod", l = { { id = 7717, n = "Ravager", p = 14.2 } } } } },
            { n = "Fake Keep", lv = "40-45", b = { { n = "Boss A", l = { { id = 7717, n = "Ravager" }, { id = 5, n = "Other" } } } } },
        },
        drops = { [117] = { { s = "Fake Boar", p = 12.4, w = 40 } } },
        tsm = { at = 1, realm = "EU PvP", p = { [7717] = { m = 123456, h = 100000 } } },
    }
end
local posts, alt, combat, loads
local function setup(d)
    Mock.reset()
    posts, alt, combat, loads = {}, false, false, {}
    _G.InCombatLockdown = function() return combat end
    _G.IsAltKeyDown = function() return alt end
    _G.IsControlKeyDown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.TorporSimGuildData, _G.C_AddOns, _G.GetAddOnInfo = nil, nil, nil
    if d then _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = d; return true end } end
    _G.GetItemInfo = function(id) if id == 7717 then return "Ravager", nil, nil, nil, nil, nil, nil, nil, nil, nil, 2500 end end
    _G.C_Item = { RequestLoadItemDataByID = function(id) loads[#loads + 1] = id end }
    _G.GetItemCount = nil
    _G.GameTooltip, _G.ItemRefTooltip, _G.ShoppingTooltip1 = nil, nil, nil
    _G.Enum = { TooltipDataType = { Item = 0, Unit = 2 } }
    _G.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) posts[#posts + 1] = { kind, fn } end }
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    return Mock.load("Diagnostics", "Json", "Settings", "Import", "Wanted", "AH", "Market", "Tooltip", "GuildData")
end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function texts(lines) local o = {}; for i, l in ipairs(lines) do o[i] = plain(l[1]) end; return o end
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function wanted(ns) ns.Tooltip.providers.wanted = function() return { { "Rank #1 for Hands", 1, 0.82, 0, 1 } } end end
local function post() for _, p in ipairs(posts) do if p[1] == 0 then return p[2] end end end
-- a fake tooltip that records lines and its hooks; RefreshData clears and rebuilds through the post-call (as the client does)
local function tip(ns, name)
    local t = { lines = {}, hooks = {}, shown = true, item = 7717, refreshes = 0 }
    function t:AddLine(l) self.lines[#self.lines + 1] = l end
    function t:HookScript(ev, fn) self.hooks[ev] = fn end
    function t:IsShown() return self.shown end
    function t:GetItem() return "x", "|Hitem:" .. self.item .. "::::|h[x]|h" end
    function t:Show() end
    function t:Build() self.lines = {}; if self.hooks.OnTooltipCleared then self.hooks.OnTooltipCleared(self) end; post()(self, { id = self.item }) end
    function t:RefreshData() self.refreshes = self.refreshes + 1; self:Build() end
    if name then _G[name] = t; ns.HookTooltip() end
    return t
end

function T.test_source_index_item_in_two_instances_built_once()
    local d = data()
    local ns = setup(d)
    local s = ns.Tooltip.Sources(7717)
    assert(#s == 2 and s[1].inst == "Scarlet Monastery - Armory" and s[1].boss == "Herod" and s[2].inst == "Fake Keep")
    d.inst[1].b[1].l[1].id = 1 -- cached: same data table is not rescanned
    assert(#ns.Tooltip.Sources(7717) == 2)
    assert(ns.Tooltip.Sources(999) == nil)
end

function T.test_compact_default_three()
    local ns = setup(data()); wanted(ns)
    local l = texts(ns.Tooltip.Lines(7717, false))
    eq(#l, 3, table.concat(l, " | "))
    eq(l[1], "TS Rank #1 for Hands")
    assert(l[2]:find("^vendor 25"), l[2])
    assert(l[3]:find("^Herod, Scarlet Monastery %- Armory 14%%") and l[3]:find("(Alt: more)", 1, true), l[3])
end

function T.test_observed_drops_when_not_in_a_loot_table()
    local ns = setup(data())
    assert(table.concat(texts(ns.Tooltip.Lines(117, true)), "\n"):find("Drop: 12%% from Fake Boar"))
    ns.Settings.Set("guildDrops", false)
    assert(not table.concat(texts(ns.Tooltip.Lines(7717, true)), "\n"):find("Dungeon:"), "setting off: no source lines")
end

function T.test_full_with_alt()
    local ns = setup(data()); wanted(ns)
    local l = texts(ns.Tooltip.Lines(7717, true))
    eq(l[1], "TorporSim"); eq(l[2], "Rank #1 for Hands")
    local all = table.concat(l, "\n")
    for _, want in ipairs({ "Vendor: 25", "Dungeon: Scarlet Monastery %- Armory %(32%-42%)", "Boss: Herod  14%%", "TSM market 12", "historical 10", "Also: Fake Keep %- Boss A", "Item ID 7717" }) do
        assert(all:find(want), want .. " missing:\n" .. all)
    end
    assert(not all:find("more)", 1, true), "no hint in full mode")
    local function at(p) for i, x in ipairs(l) do if x:find(p) then return i end end end
    assert(at("Rank") < at("Vendor") and at("Vendor") < at("Dungeon") and at("Dungeon") < at("TSM") and at("TSM") < at("Also") and at("Also") < at("Item ID"))
end

function T.test_budget_two_and_zero()
    local ns = setup(data()); wanted(ns)
    ns.Settings.Set("tipBudget", 2)
    eq(#ns.Tooltip.Lines(7717, false), 2)
    ns.Settings.Set("tipBudget", 0)
    eq(#ns.Tooltip.Lines(7717, false), 0, "0: nothing without the key")
    assert(#ns.Tooltip.Lines(7717, true) >= 7, "everything with it")
end

function T.test_combat_budget_one()
    local ns = setup(data()); wanted(ns)
    combat = true
    local l = texts(ns.Tooltip.Lines(7717, false))
    eq(#l, 1); assert(l[1]:find("^TS Rank #1") and l[1]:find("(Alt: more)", 1, true), l[1])
end

function T.test_ctrl_key_and_always_full()
    local ns = setup(data()); wanted(ns)
    ns.Settings.Set("tipKey", "CTRL")
    _G.IsControlKeyDown = function() return true end
    eq(ns.Tooltip.Full(), true)
    assert(plain(ns.Tooltip.Lines(7717, false)[3][1]):find("(Ctrl: more)", 1, true))
    ns.Settings.Set("tipKey", "SHIFT"); eq(ns.Tooltip.Key(), "ALT", "never Shift: the game's compare key")
    ns.Settings.Set("tipKey", "NONE"); eq(ns.Tooltip.Full(), true)
end

function T.test_modifier_rebuilds_once()
    local ns = setup(data()); wanted(ns)
    local g = tip(ns, "GameTooltip")
    g:Build()
    eq(#g.lines, 3, "compact")
    alt = true
    eq(ns.Tooltip.OnModifier("LALT"), 1); eq(g.refreshes, 1)
    local n = #g.lines
    assert(n >= 8 and plain(g.lines[1]) == "TorporSim", "full lines after Alt: " .. n)
    local seen = {}
    for _, l in ipairs(g.lines) do assert(not seen[l], "duplicate " .. l); seen[l] = true end
    alt = false
    ns.Tooltip.OnModifier("LALT"); eq(#g.lines, 3, "compact again")
    eq(ns.Tooltip.OnModifier("LSHIFT"), 0); eq(g.refreshes, 2, "Shift: no rebuild")
end

function T.test_rebuild_not_dropped_by_guard()
    local ns = setup(data()); wanted(ns)
    local g = tip(ns, "GameTooltip")
    g:Build(); eq(#g.lines, 3)
    g:Build(); eq(#g.lines, 3, "a fresh build (cleared in between) draws again")
end

function T.test_recipe_drawn_once()
    local ns = setup(data()); wanted(ns)
    local g = tip(ns, "GameTooltip")
    g:Build()
    post()(g, { id = 117 }) -- the crafted item inside the recipe, same build
    eq(#g.lines, 3)
end

function T.test_tooltip_without_clear_hook_draws_every_build()
    local ns = setup(data()); wanted(ns)
    local t = tip(ns) -- not hooked (another addon's tooltip): no guard, or rebuilds would lose our lines
    post()(t, { id = 7717 }); post()(t, { id = 7717 })
    eq(#t.lines, 6)
end

function T.test_comparison_tooltips_ignored()
    local ns = setup(data()); wanted(ns)
    local s = tip(ns, "ShoppingTooltip1")
    post()(s, { id = 7717 })
    eq(#s.lines, 0)
end

function T.test_forbidden_or_secret_skipped()
    local ns = setup(data()); wanted(ns)
    local t = tip(ns)
    t.IsForbidden = function() return true end
    eq(ns.Tooltip.Render(t, 7717), 0)
    t.IsForbidden = nil
    t.GetWidth = function() return Mock.SECRET end
    eq(ns.Tooltip.Render(t, 7717), 0)
    t.GetWidth = function() error("no width") end
    eq(ns.Tooltip.Render(t, 7717), 0)
    eq(#t.lines, 0)
end

function T.test_provider_error_isolated()
    local ns = setup(data()); wanted(ns)
    ns.Tooltip.providers.tsm = function() error("TorporSim tsm boom") end
    local l = texts(ns.Tooltip.Lines(7717, true))
    assert(#l >= 6, "the other lines draw")
    eq(#TorporSimDB.errors, 1); eq(TorporSimDB.errors[1].module, "Tooltip.tsm")
    ns.Tooltip.Lines(7717, true)
    eq(#TorporSimDB.errors, 1, "a second hover adds no new entry")
end

function T.test_cache_miss_partial()
    local ns = setup(data()); wanted(ns)
    _G.GetItemInfo = function() return nil end
    local g = tip(ns, "GameTooltip")
    g:Build(); g:Build()
    local all = plain(table.concat(g.lines, "\n"))
    assert(not all:find("vendor"), "no price without item info")
    assert(all:find("Herod"), "the source line needs no item info")
    eq(#loads, 1, "one load request")
    _G.GetItemInfo = function() return "Ravager", nil, nil, nil, nil, nil, nil, nil, nil, nil, 2500 end
    g:Build()
    assert(plain(table.concat(g.lines, "\n")):find("vendor 25"), "the price line after the data arrived")
end

function T.test_no_missing_glyphs_and_big_price()
    local d = data(); d.tsm.p[7717] = { m = 2500000000, h = 2500000000 }
    local ns = setup(d); wanted(ns)
    for _, full in ipairs({ false, true }) do
        for _, l in ipairs(ns.Tooltip.Lines(7717, full)) do
            for _, g in ipairs({ "\226\156\147", "\226\137\136", "\226\134\146", "\194\183" }) do assert(not l[1]:find(g, 1, true), "glyph in " .. l[1]) end
        end
    end
    local all = plain(table.concat(texts(ns.Tooltip.Lines(7717, true)), "\n"))
    assert(all:find("TSM market 250000g") or all:find("TSM market 250,000g"), "2.5e9 copper renders:\n" .. all)
end

-- alt counts (F359: one compact line, per-character rows with the key): tests/alts_views_test.lua

function T.test_single_hook()
    local ns = setup(data())
    ns.HookTooltip(); ns.HookTooltip()
    local items = 0
    for _, p in ipairs(posts) do if p[1] == 0 then items = items + 1 end end
    eq(items, 1, "one item post-call for the addon (Wanted and Market are providers)")
end

-- the runner has no teardown: leave no tooltip globals behind for the test files that run after this one
for name, fn in pairs(T) do
    T[name] = function()
        local ok, err = pcall(fn)
        _G.Enum, _G.TooltipDataProcessor, _G.GameTooltip, _G.ItemRefTooltip, _G.ShoppingTooltip1, _G.C_Item = nil, nil, nil, nil, nil, nil
        _G.IsAltKeyDown, _G.IsControlKeyDown = nil, nil
        if not ok then error(err, 0) end
    end
end

return T
