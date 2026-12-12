-- 4.20 F249 (naowh-bis-deltas F): "Other specs" line on item tooltips: ranks of the item on the pre-raid lists of every other spec.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function plain(s) return (tostring(s):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function setup(db)
    Mock.reset()
    _G.GameTooltip, _G.ItemRefTooltip, _G.TooltipDataProcessor, _G.Enum = nil, nil, nil, nil
    _G.InCombatLockdown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.TorporSimDB, _G.TorporSimCharDB = db or {}, {}
    return Mock.load("Diagnostics", "Json", "Settings", "Level", "BiS", "Tooltip", "Tools")
end
local function plans()
    return { settings = { tipOtherSpecs = true }, plans = {
        ["shaman:Enhancement"] = { meta = { spec = "Enhancement" }, set = { ["10"] = 100 } },
        ["shaman:Elemental"] = { meta = { spec = "Elemental" }, set = { ["10"] = 100 } },
        ["mage:Fire"] = { meta = { spec = "Fire" }, set = { ["10"] = 100 }, bis = { { name = "P1", set = { ["1"] = 500 } } } },
        ["mage:Frost"] = { meta = { spec = "Frost" }, set = { ["1"] = 500 } },
        ["rogue:Combat"] = { meta = { spec = "Combat" }, set = { ["1"] = 500 } },
    }, bis_lists = { warrior = { n = 1, [1] = { id = 1, name = "L", spec = "Fury", slots = { ["10"] = { 7, 100 } } } } } }
end
local function names(r) local o = {}; for i, v in ipairs(r) do o[i] = v.class .. ":" .. v.spec .. "#" .. v.rank end; table.sort(o); return table.concat(o, ",") end

function T.test_other_specs_line_excludes_own()
    local ns = setup(plans())
    ns.Level.SpecName = function() return "Enhancement" end
    local r = ns.BiS.OtherSpecs(100)
    assert(names(r) == "mage:Fire#1,shaman:Elemental#1,warrior:Fury#2", names(r))
    assert(not ns.BiS.OtherSpecs(12345))
end

function T.test_line_names_spec_only_when_class_has_two()
    local ns = setup(plans())
    ns.Level.SpecName = function() return "Enhancement" end
    local l = ns.Tooltip.OtherSpecsLine(500)
    assert(l, "line")
    local p = plain(l)
    assert(p:find("Mage Fire #1", 1, true) or p:find("Mage Frost #1", 1, true), p) -- two mage specs: spec named
    assert(p:find("Rogue #1", 1, true) and not p:find("Rogue Combat", 1, true), p)
end

function T.test_off_by_default_and_provider_budgeted()
    local db = plans(); db.settings = nil
    local ns = setup(db)
    ns.Level.SpecName = function() return "Enhancement" end
    assert(ns.Tooltip.OtherSpecsLine(500) == nil)
    local lines = ns.Tooltip.Lines(500, true)
    for _, l in ipairs(lines) do assert(not plain(l[1]):find("Other specs", 1, true)) end
    _G.TorporSimDB.settings = { tipOtherSpecs = true }
    local found
    for _, l in ipairs(ns.Tooltip.Lines(500, true)) do if plain(l[1]):find("Other specs", 1, true) then found = true end end
    assert(found, "on")
end

function T.test_four_per_line_and_tool()
    local db = plans()
    for i, c in ipairs({ "druid", "priest", "hunter", "paladin", "warlock", "mage" }) do db.plans[c .. ":S" .. i] = { meta = { spec = "S" .. i }, set = { ["1"] = 500 } } end
    local ns = setup(db)
    ns.Level.SpecName = function() return "Enhancement" end
    local ls = ns.Tooltip.OtherSpecsLines(500)
    assert(#ls >= 2, #ls)
    for _, l in ipairs(ls) do local _, n = plain(l):gsub(" #%d", ""); assert(n <= 4, plain(l)) end
    ns.Tooltip.RegisterTools()
    local r = ns.Tools.Call("tooltip.other_specs", { item = 100 })
    assert(r.ok and r.r.item == 100 and r.r.n == 3, tostring(r.err or r.r.n))
    assert(ns.Tools.reg["tooltip.other_specs"].kind == "read")
end

function T.test_named_lists_rank_below_sim_set_and_guards()
    local db = plans()
    db.plans["mage:Fire"].set = { ["10"] = 100 }
    db.plans["mage:Fire"].bis = { { name = "Pre-BiS", set = { ["1"] = 777 } } }
    db.plans["druid:?"] = { meta = { spec = "?" }, set = { ["1"] = 888 } }
    local ns = setup(db)
    ns.Level.SpecName = function() return "?" end -- unknown own spec: nothing excluded
    local r = ns.BiS.OtherSpecs(777)
    assert(names(r) == "mage:Fire#2", names(r)) -- pre-BiS is not shown as #1
    assert(names(ns.BiS.OtherSpecs(100)):find("mage:Fire#1", 1, true))
    assert(not ns.BiS.OtherSpecs(888), "spec ? skipped")
    assert(names(ns.BiS.OtherSpecs(100)):find("shaman:Enhancement#1", 1, true), "own spec kept when unknown")
    ns.Level.SpecName = function() return "enhancement" end
    assert(not names(ns.BiS.OtherSpecs(100)):find("Enhancement", 1, true), "case-insensitive own spec")
    ns.Tooltip.RegisterTools(); ns.Tooltip.RegisterTools()
    assert(ns.Tools.Call("tooltip.other_specs", { item = 777 }).ok)
end

return T
