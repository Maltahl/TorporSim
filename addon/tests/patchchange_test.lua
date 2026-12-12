-- F170: patch-change detector (Log.lua): a vendor price or trainer cost/level that differs from what was seen before, and a
-- spell new at a trainer already seen, is logged to TorporSimDB.patchChanges; John reads/clears it (patch.changes, patch.clear).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Log", "Market", "Crafts", "Tools")
    _G.CreateFrame = cf
    return ns
end
local function merchant(price, qty)
    _G.GetNumTrainerServices = nil
    _G.GetMerchantNumItems = function() return 1 end
    _G.GetMerchantItemLink = function() return "|Hitem:2321::|h[Fine Thread]|h" end
    _G.UnitName = function() return "Mathias" end
    _G.C_MerchantFrame = { GetItemInfo = function() return { price = price, stackCount = qty or 1, name = "Fine Thread" } end }
end
local function trainer(rows)
    _G.GetNumTrainerServices = function() return #rows end
    _G.GetTrainerServiceInfo = function(i) return rows[i].name, "available", nil, nil, "Rank 1" end
    _G.GetTrainerServiceLevelReq = function(i) return rows[i].lv end
    _G.GetTrainerServiceCost = function(i) return rows[i].cost end
    _G.C_TooltipInfo = { GetTrainerService = function(i) return { id = rows[i].id } end }
    _G.UnitLevel = function() return 30 end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.IsTradeskillTrainer = function() return false end
end

function T.test_first_sight_is_not_a_change_but_a_new_price_is()
    local ns = load()
    merchant(200, 2)
    ns.Crafts.ReadMerchant()
    eq(#ns.Log.PatchChanges(), 0, "first sight: nothing to compare")
    ns.Crafts.ReadMerchant()
    eq(#ns.Log.PatchChanges(), 0, "same price again")
    merchant(300, 2)
    ns.Crafts.ReadMerchant()
    local c = ns.Log.PatchChanges()
    eq(#c, 1); eq(c[1].kind, "vendor"); eq(c[1].id, 2321); eq(c[1].old, 100); eq(c[1].new, 150)
    eq(_G.TorporSimDB.vendorSeen[2321], 150, "the seen price still replaces the old one")
end

function T.test_trainer_cost_level_and_new_spell()
    local ns = load()
    trainer({ { name = "Frostbolt", lv = 8, cost = 200, id = 205 } })
    ns.Log.OnEvent("TRAINER_SHOW")
    eq(#ns.Log.PatchChanges(), 0, "first visit fills the catalog quietly")
    trainer({ { name = "Frostbolt", lv = 10, cost = 300, id = 205 }, { name = "Blink", lv = 20, cost = 900, id = 1953 } })
    ns.Log.OnEvent("TRAINER_SHOW")
    local c = ns.Log.PatchChanges()
    eq(#c, 3)
    local by = {}
    for _, x in ipairs(c) do by[x.kind] = x end
    eq(by.trainer_cost.old, 200); eq(by.trainer_cost.new, 300); eq(by.trainer_level.new, 10)
    eq(by.trainer_new.id, 1953)
end

function T.test_list_is_capped_and_clear_works()
    local ns = load()
    for i = 1, 130 do ns.Log.NotePatch({ kind = "vendor", id = i, old = 1, new = 2 }) end
    eq(#ns.Log.PatchChanges(), 100, "capped, oldest dropped")
    eq(ns.Log.PatchChanges()[1].id, 31)
    ns.Log.ClearPatch()
    eq(#ns.Log.PatchChanges(), 0)
end

function T.test_john_tools()
    local ns = load()
    local TL = ns.Tools
    assert(TL.reg["patch.changes"] and TL.reg["patch.clear"], "registered")
    eq(TL.reg["patch.changes"].kind, "read"); eq(TL.reg["patch.clear"].kind, "action")
    ns.Log.NotePatch({ kind = "vendor", id = 5, old = 10, new = 20 })
    local r = TL.reg["patch.changes"].run({})
    eq(r.n, 1); eq(r.rows[1].id, 5)
    TL.reg["patch.clear"].run({})
    eq(#ns.Log.PatchChanges(), 0)
end

return T
