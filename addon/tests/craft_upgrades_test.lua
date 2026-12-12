-- F392: 'Only upgrades' filter in the Craft.lua dock (spec blackthornes-ts R-UPGRADECRAFT). Pure filter, bounded setting, John tools.
-- Deps: F244 BiS/Wanted (ns.Delta), F285 dock rows (C.Scan rows), F300 Tools.lua registry; all present on the base.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...) Mock.reset(); _G.TorporSimCharDB = nil; _G.TorporSimDB = nil; return Mock.load(...) end

local GAIN = { [11] = 7.4, [12] = -2, [13] = 0, [15] = 0.5 }
local function delta(id) return GAIN[id] end
local ROWS = { { name = "A", itemId = 11 }, { name = "B", itemId = 12 }, { name = "C", itemId = 13 }, { name = "D" },
    { name = "E", itemId = 14 }, { name = "F", itemId = 15 } }

function T.test_filter_keeps_only_positive_delta()
    local C = load("Craft").Craft
    local out = C.FilterUpgrades(ROWS, delta)
    eq(#out, 2, "A and F only"); eq(out[1].name, "A"); eq(out[2].name, "F")
    eq(out[1].gain, 7.4, "gain carried for the row")
    eq(#ROWS, 6, "input untouched"); eq(ROWS[1].gain, nil, "no mutation")
    eq(#C.FilterUpgrades(nil, delta), 0); eq(#C.FilterUpgrades(ROWS, nil), 0, "no delta function: nothing is an upgrade")
    eq(#C.FilterUpgrades({ { itemId = 11 } }, function() error("boom") end), 0, "a failing delta drops the row, never throws")
    eq(#C.FilterUpgrades({ { itemId = 11 } }, function() return 0/0 end), 0, "NaN is not an upgrade")
end

function T.test_setting_default_off_and_bounded()
    local C = load("Craft").Craft
    eq(C.OnlyUpgrades(), false, "off by default")
    eq(C.SetOnlyUpgrades(true), true); eq(C.OnlyUpgrades(), true)
    eq(TorporSimCharDB.craft.onlyUpgrades, true)
    C.SetOnlyUpgrades("junk"); eq(C.OnlyUpgrades(), false, "only a real true turns it on")
    TorporSimCharDB.craft = { onlyUpgrades = "x", junk = string.rep("z", 1000) }
    eq(C.OnlyUpgrades(), false, "garbage in the saved value reads as off")
    C.SetOnlyUpgrades(false)
    local n = 0; for _ in pairs(TorporSimCharDB.craft) do n = n + 1 end
    eq(n, 1, "only the one key is ever stored"); eq(TorporSimCharDB.craft.onlyUpgrades, false)
    TorporSimCharDB = { craft = "bad" }; eq(C.OnlyUpgrades(), false, "wrong table type survives"); C.SetOnlyUpgrades(true); eq(C.OnlyUpgrades(), true)
end

function T.test_hidden_without_plan_and_shown_rows()
    local ns = load("Craft")
    local C = ns.Craft
    ns.Delta = delta
    eq(C.UpgradeAvailable(), false, "no plan: toggle hidden")
    C.SetOnlyUpgrades(true)
    eq(#C.Shown(ROWS), 6, "no plan: the filter never hides anything")
    TorporSimDB = { plan = { v = 1 } }
    eq(C.UpgradeAvailable(), true)
    eq(#C.Shown(ROWS), 2, "plan + on: filtered")
    C.SetOnlyUpgrades(false)
    eq(#C.Shown(ROWS), 6, "off: all rows")
end

function T.test_with_real_wanted_delta()
    local ns = load("Json", "Import", "Wanted", "Craft")
    local C = ns.Craft
    _G.GetInventoryItemLink = function(_, slot) return slot == 1 and "|cff|Hitem:12002:0|h[x]|h|r" or nil end -- worn 12002, as wanted_test
    local f = assert(io.open(Mock.addon_dir .. "/../../tests/fixtures/plan-export.txt", "rb")); local s = f:read("*a"); f:close()
    assert(ns.ImportPlan(s))
    local g = ns.Delta(12001)
    assert(g and g > 0, "fixture item 12001 is an upgrade over an empty slot")
    local out = C.FilterUpgrades({ { itemId = 12001, name = "up" }, { itemId = 99999, name = "unlisted" } }, ns.Delta)
    eq(#out, 1); eq(out[1].name, "up")
    C.SetOnlyUpgrades(true)
    eq(#C.Shown({ { itemId = 99999 } }), 0, "unlisted output is not an upgrade")
end

function T.test_john_tools()
    local ns = load("Tools", "Craft")
    local C, TL = ns.Craft, ns.Tools
    ns.Delta = delta
    C.RegisterTools()
    assert(TL.reg["craft.upgrades_only"] and TL.reg["craft.upgrades_count"], "both tools registered")
    eq(TL.reg["craft.upgrades_only"].kind, "action"); eq(TL.reg["craft.upgrades_count"].kind, "read")
    C.rows = ROWS
    ns.Compat.TradeSkill = function() return { rows = {} } end -- the profession window is open
    TorporSimDB = TorporSimDB or {}; TorporSimDB.plan = { v = 1 }
    local r = TL.reg["craft.upgrades_count"].run({})
    eq(r.n, 2, "count of upgrade rows in the last scan"); eq(r.on, false); eq(r.plan, true)
    local r2 = TL.reg["craft.upgrades_only"].run({ on = true })
    eq(r2.on, true); eq(C.OnlyUpgrades(), true)
    eq(TL.reg["craft.upgrades_only"].run({}).on, false, "no arg toggles")
    assert(TL.reg["craft.upgrades_only"].args.on.type == "boolean")
end

function T.test_toc_and_no_forbidden_api()
    local f = assert(io.open(Mock.addon_dir .. "/Craft.lua")); local src = f:read("*a"); f:close()
    assert(not src:find("DoTradeSkill", 1, true), "never DoTradeSkill")
    assert(not src:find("format%(\"[^\n]-%%d"), "no %d in a string.format in Craft.lua (use %.0f)")
end

function T.test_plan_rows_never_filtered_and_nits()
    local ns = load("Tools", "Craft")
    local C = ns.Craft
    ns.Delta = delta; TorporSimDB = { plan = { v = 1 } }
    C.SetOnlyUpgrades(true)
    local profitRows, planRows = C.Views(ROWS)
    eq(#profitRows, 2, "profit list filtered"); eq(#planRows, 6, "skill-up plan and next step use every recipe")
    C.SetOnlyUpgrades(false)
    eq(#select(1, C.Views(ROWS)), 6)
    eq(C.IconOf(11), "Interface\\Icons\\INV_Misc_QuestionMark", "no icon -> fallback")
    ns.Compat.ItemIcon = function() return "" end
    eq(C.IconOf(11), "Interface\\Icons\\INV_Misc_QuestionMark", "empty string -> fallback")
    ns.Compat.ItemIcon = function() return 134 end
    eq(C.IconOf(11), 134)
    C.RegisterTools(); C.rows = ROWS; C.SetOnlyUpgrades(false)
    ns.Compat.TradeSkill = function() return nil end
    eq(ns.Tools.reg["craft.upgrades_count"].run({}).n, nil, "window closed: no stale count")
    ns.Compat.TradeSkill = function() return { rows = {} } end
    eq(ns.Tools.reg["craft.upgrades_count"].run({}).n, 2)
end

return T
