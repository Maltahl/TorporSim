-- Enchant Stack (4.21 P5): the planned-enchants stack over the worn ones. Enchants.lua already stores the plans
-- (TorporSimCharDB.plannerEnch); this pins the stack view: one row per decided slot, saying whether the plan differs from
-- what is worn. "None on purpose" (false) is a decision, not a stack entry.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local DATA = {
    [102] = { n = "Bracer - Greater Agility", sp = 1003, st = { agi = 9 } },
    [103] = { n = "Bracer - Cheap Agility", sp = 1004, st = { agi = 9 } },
    [200] = { n = "Chest - Stamina", sp = 2001, st = { sta = 6 } },
}

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.UnitLevel = function() return 60 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local worn = o.worn or { [9] = { 500, "INVTYPE_WRIST", 0 }, [5] = { 501, "INVTYPE_CHEST", 0 } }
    _G.GetInventoryItemLink = function(_, inv) local w = worn[inv]; return w and ("|Hitem:" .. w[1] .. ":" .. w[3] .. ":0:0:0:0:0:0:60|h[x]|h") end
    _G.C_Item = { GetItemInfoInstant = function(x) for _, w in pairs(worn) do if tostring(x):find("item:" .. w[1] .. ":", 1, true) then return w[1], "Armor", "x", w[2], 1 end end end }
    local ns = Mock.load("Json", "Settings", "Level", "EnchantData", "Enchants", "Tools")
    ns.EnchantData = o.data or DATA
    ns.Enchants.Reset()
    return ns, ns.Enchants
end

function T.test_stack_is_pending_while_there_are_no_plans_and_no_data()
    local _, E = setup({ data = {} })
    local rows = E.StackRows()
    eq(rows[1].k, "step", "row shape")
    assert(rows[1].name:find("pending: data not parsed yet"), "pending wording while the table is empty")
end

function T.test_stack_lists_the_planned_enchant_per_slot()
    local _, E = setup()
    E.SetPlanned(9, 102)
    local rows = E.StackRows()
    eq(#rows, 1, "one decided slot")
    local r = rows[1]
    eq(r.inv, 9, "slot")
    eq(r.slot, "INVTYPE_WRIST", "location")
    eq(r.plannedId, 102, "planned id")
    eq(r.plannedName, "Bracer - Greater Agility", "planned name")
    eq(r.status, "planned", "differs from worn")
end

function T.test_a_plan_that_is_already_worn_says_so()
    local _, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 102 } } })
    E.SetPlanned(9, 102)
    local rows = E.StackRows()
    eq(#rows, 1, "one row")
    eq(rows[1].status, "worn", "already worn")
end

function T.test_none_on_purpose_is_not_a_stack_entry()
    local _, E = setup()
    E.SetPlanned(9, false)
    E.SetPlanned(5, 200)
    local rows = E.StackRows()
    eq(#rows, 1, "only the decided slot")
    eq(rows[1].inv, 5, "the chest")
    eq(rows[1].plannedId, 200, "chest plan")
end

function T.test_john_reads_the_same_stack()
    local ns, E = setup()
    E.SetPlanned(9, 103)
    ns.Tools = nil
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local r = ns.Tools.reg["enchant.stack"]
    assert(r, "enchant.stack registered")
    eq(r.kind, "read", "a read tool")
    local out = r.run({})
    eq(out.pending, false, "data is parsed")
    eq(#out.rows, 1, "one row")
    eq(out.rows[1].plannedId, 103, "same numbers John sees")
end

return T