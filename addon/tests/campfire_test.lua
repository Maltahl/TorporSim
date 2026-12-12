-- Campfire.lua (F153): camp feature list, Legacy Points route, biome cheat sheet, consumable cost caps, the folded levelling-page rows and
-- John tools. The camp/biome/cost tables are PENDING (spec parse not done): tests pin structure and logic, never real numbers.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "Crafts", "Campfire")
    return ns, ns.Campfire
end

function T.test_data_tables_are_marked_pending_and_features_have_no_invented_numbers()
    local _, CF = load()
    assert(CF.PENDING == true, "unverified data flag")
    local names = {}
    for _, f in ipairs(CF.FEATURES) do names[#names + 1] = f.name; assert(f.bonus == nil, "no invented bonus for " .. f.name); assert(f.icon, "icon for " .. f.name) end
    eq(#names, 11, "the 11 camp features of the spec")
    assert(table.concat(names, ","):find("Lodestone") and table.concat(names, ","):find("Mana Well"))
    local rows = CF.CampRows()
    eq(rows[1].k, "sec"); eq(rows[2].k, "camp"); assert(rows[2].sub:find("pending"), rows[2].sub)
end

function T.test_legacy_route_spends_points_in_order_and_stops_at_max()
    local _, CF = load()
    local r = CF.LegacyRoute({ chef = 0, barter = 0, overtime = 0 }, 7, { "chef", "overtime", "barter" })
    eq(r.steps[1].key, "chef"); eq(r.steps[1].from, 0); eq(r.steps[1].to, 5)
    eq(r.steps[2].key, "overtime"); eq(r.steps[2].to, 2, "2 points left over")
    eq(r.spent, 7); eq(r.left, 0)
    local r2 = CF.LegacyRoute({ chef = 5, barter = 2, overtime = 5 }, 3)
    eq(#r2.steps, 0); eq(r2.left, 3, "everything maxed")
    local r3 = CF.LegacyRoute({}, nil)
    eq(#r3.steps, 0); eq(r3.points, nil, "no point count known")
    local r4 = CF.LegacyRoute({ chef = 9, barter = -3 }, 1, { "barter" }) -- junk ranks clamp
    eq(r4.steps[1].from, 0)
end

function T.test_legacy_rows_say_when_points_are_unknown_and_use_detected_ranks()
    local ns, CF = load()
    local rows = CF.LegacyRows()
    assert(rows[2].name:find("points"), "asks for the point count: " .. tostring(rows[2].name))
    _G.TorporSimCharDB.legacyPoints = 2
    _G.TorporSimCharDB.legacyFound = { chef = 1 }
    rows = CF.LegacyRows()
    local found
    for _, r in ipairs(rows) do if r.k == "step" and r.name:find("Master Chef") then found = r end end
    assert(found and found.val == "1 > 3", tostring(found and found.val))
    assert(found.icon, "icon on route rows")
end

function T.test_set_points_clamps_and_rejects_junk()
    local _, CF = load()
    eq(CF.SetPoints(12), 12); eq(_G.TorporSimCharDB.legacyPoints, 12)
    eq(CF.SetPoints(-4), 0); eq(CF.SetPoints(99999), 999)
    eq(CF.SetPoints("x"), nil); eq(CF.SetPoints(0 / 0), nil)
    eq(_G.TorporSimCharDB.legacyPoints, 999, "junk leaves the value")
end

function T.test_biome_sheet_pending_rows_and_custom_data()
    local _, CF = load()
    local rows = CF.BiomeRows()
    eq(rows[1].k, "sec"); assert(rows[2].name:find("pending"), rows[2].name)
    CF.BIOMES = { { name = "Fake Wood", zones = "Elwynn", camp = "tent", note = "n" } }
    rows = CF.BiomeRows()
    eq(rows[2].name, "Fake Wood"); eq(rows[2].val, "tent")
end

function T.test_cost_cap_flags_items_over_the_cap_and_sums()
    local _, CF = load()
    local list = { { id = 1, name = "A", price = 5000, qty = 2 }, { id = 2, name = "B", price = 30000, qty = 1 }, { id = 3, name = "C", qty = 4 } }
    local r = CF.CostCap(list, 35000)
    eq(r.total, 40000); eq(r.over, 5000); eq(r.unpriced, 1)
    eq(r.rows[1].name, "B", "dearest first"); eq(r.rows[1].cost, 30000)
    assert(r.rows[1].over == false and r.rows[2].over == true, "the item that crosses the cap is flagged")
    eq(r.rows[3].cost, nil, "unpriced stays unpriced")
    local r2 = CF.CostCap(list, nil)
    eq(r2.over, nil, "no cap set: nothing over")
    local r3 = CF.CostCap({ { id = 1, name = "A", price = -5, qty = 1e9 }, "junk" }, 100)
    eq(r3.total, 0, "negative price ignored"); eq(r3.unpriced, 1, "a negative price counts as unpriced, junk entries are skipped")
end

function T.test_consume_rows_price_from_market_and_cap_from_charDB()
    local ns, CF = load()
    ns.Market = { Price = function(id) return id == 7 and 12000 or nil end }
    CF.CONSUMES = { { id = 7, name = "Fake Flask", qty = 1 } }
    _G.TorporSimCharDB.consCap = 10000
    local rows = CF.ConsumeRows()
    eq(rows[1].k, "sec"); assert(rows[1].name:find("cap"), rows[1].name)
    local r = rows[2]
    eq(r.k, "loot"); eq(r.itemId, 7); assert(r.sub:find("over"), tostring(r.sub))
    eq(CF.SetCap(25), 250000); eq(_G.TorporSimCharDB.consCap, 250000, "gold in, copper stored")
    eq(CF.SetCap(-1), nil)
end

function T.test_consume_rows_pending_when_no_table()
    local _, CF = load()
    local rows = CF.ConsumeRows()
    assert(rows[2].name:find("pending"), rows[2].name)
end

function T.test_page_cycles_sections_and_back_row()
    local _, CF = load()
    local m = CF.Page()
    eq(m.sectionName, "Camp planner"); assert(m.rows[1].k == "step" and m.rows[1].fn, "back row first")
    m.btns[1][2]()
    eq(CF.Page().sectionName, "Legacy Points route")
    m.btns[1][2](); m.btns[1][2]()
    eq(CF.Page().sectionName, "Consumable cost caps")
    m.btns[1][2]()
    eq(CF.Page().sectionName, "Camp planner", "wraps")
    assert(m.head:find("pending"))
end

function T.test_john_tools_registered_and_safe()
    local ns, CF = load()
    for _, n in ipairs({ "camp.features", "camp.legacy_route", "camp.consume_cap", "camp.set_legacy_points", "camp.set_cap" }) do
        assert(ns.Tools.reg[n], n)
        assert(not ns.Tools.ProtectedName(n), n .. " is not a protected verb")
    end
    local r = ns.Tools.Call("camp.set_legacy_points", { n = 4 })
    assert(r.ok, tostring(r.err)); eq(_G.TorporSimCharDB.legacyPoints, 4)
    r = ns.Tools.Call("camp.legacy_route", {})
    assert(r.ok and r.r.points == 4 and r.r.left == 0, "route from stored points")
    r = ns.Tools.Call("camp.set_cap", { gold = 5 })
    eq(_G.TorporSimCharDB.consCap, 50000)
    assert(ns.Tools.Call("camp.features", {}).ok)
    r = ns.Tools.Call("camp.set_legacy_points", { n = 1e9 })
    eq(r.ok, false, "out of range refused by the schema")
end

function T.test_legacy_route_tool_is_marked_pending_with_pending_steps()
    local ns, CF = load()
    ns.Tools.Call("camp.set_legacy_points", { n = 4 })
    local r = ns.Tools.Call("camp.legacy_route", {}).r
    eq(r.pending, true, "placeholders in use")
    assert(#r.steps > 0 and r.steps[1].pending == true, "each step pending")
    CF.PENDING = false
    r = ns.Tools.Call("camp.legacy_route", {}).r
    eq(r.pending, false); eq(r.steps[1].pending, false)
    CF.PENDING = true
    local rows = CF.LegacyRows()
    local found
    for _, x in ipairs(rows) do if x.sub and x.sub:find("assumed 1 point/rank", 1, true) then found = true end end
    assert(found, "step rows say the cost is assumed")
end

function T.test_consume_cap_tool_is_pending_with_nil_totals_while_list_empty()
    local ns, CF = load()
    local r = ns.Tools.Call("camp.consume_cap", {}).r
    eq(r.pending, true); eq(r.total, nil); eq(r.over, nil)
    CF.CONSUMES[1] = { id = 1, name = "x", qty = 1 }
    r = ns.Tools.Call("camp.consume_cap", {}).r
    eq(r.pending, false); eq(r.total, 0)
end

function T.test_fold_adds_entry_row_then_swaps_to_the_camp_page()
    local _, CF = load()
    local m = { head = "route", rows = { { k = "step", name = "one" } }, btns = { { "Back", function() end } } }
    local f = CF.Fold(m)
    eq(f.rows[1].icon, "INV_Misc_Tent_01"); eq(f.rows[2].name, "one"); eq(#m.rows, 1, "the route's own model is not changed")
    eq(f.head, "route"); eq(f.btns, m.btns)
    f.rows[1].fn()
    local g = CF.Fold(m)
    eq(g.sectionName, "Camp planner")
    g.rows[1].fn()
    eq(CF.Fold(m).head, "route", "back row returns to the route")
    eq(CF.Fold({ msg = "x" }).msg, "x", "an absent-data model passes through")
end

return T
