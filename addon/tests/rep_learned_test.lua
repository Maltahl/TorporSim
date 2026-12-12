-- Rep.lua learning (F231): merchant gear stock/prices/NPC spot, trainer spot and teach range, gear rewards of quests, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools")
    ns.Way = { PlayerPos = function() return 1429, 42.5, 61.26 end }
    return ns, ns.Rep
end
-- gear ids 100-199 (equipLoc set), 900 = reagent
local function api(over)
    local items = over.items or { { 101, 5000 }, { 102, 12000 }, { 900, 50 } }
    local a = {
        GetMerchantNumItems = function() return #items end,
        GetMerchantItemID = function(i) return items[i] and items[i][1] end,
        GetMerchantItemInfo = function(i) return "n", 1, items[i][2], 1, nil, true, nil, false end,
        UnitGUID = function() return over.guid or "Creature-0-1-2-3-4567-000000" end,
        UnitName = function() return "Quartermaster Bo" end,
        GetItemInfoInstant = function(id) if id < 200 then return id, "Armor", "Plate", "INVTYPE_CHEST", 1, 4, 4 end return id, "Trade Goods", "x", "", 1, 7, 0 end,
        GetRealZoneText = function() return "Stormwind City" end,
        C_TooltipInfo = over.tip,
    }
    return a
end

function T.test_learn_merchant_stores_gear_price_and_spot()
    local ns, R = setup()
    eq(R.LearnMerchant(api({}), 1000), 2, "gear items stored")
    local v = _G.TorporSimDB.learned.vendors[4567]
    eq(v.items[101], 5000); eq(v.items[102], 12000); assert(v.items[900] == nil, "reagent skipped")
    eq(v.zone, "Stormwind City"); eq(v.x, 42.5); eq(v.y, 61.3); eq(v.at, 1000); eq(v.name, "Quartermaster Bo")
end

function T.test_learn_merchant_survives_missing_or_throwing_tooltip_api()
    local ns, R = setup()
    eq(R.LearnMerchant(api({ tip = { GetMerchantItem = function() error("boom") end } }), 1), 2, "throwing tooltip")
    ns, R = setup()
    eq(R.LearnMerchant(api({ tip = {} }), 1), 2, "no GetMerchantItem")
    ns, R = setup()
    local a = api({ tip = { GetMerchantItem = function() return { lines = { { leftText = "Requires Honored" }, { leftText = "Plate" } } } end } })
    R.LearnMerchant(a, 1)
    eq(_G.TorporSimDB.learned.vendors[4567].need[101], "Requires Honored", "requirement line kept")
end

function T.test_learn_merchant_is_bounded()
    local ns, R = setup()
    for n = 1, R.VENDORS_MAX + 20 do R.LearnMerchant(api({ guid = "Creature-0-1-2-3-" .. n .. "-0" }), n) end
    local c = 0
    for _ in pairs(_G.TorporSimDB.learned.vendors) do c = c + 1 end
    eq(c, R.VENDORS_MAX, "vendor cap")
    assert(_G.TorporSimDB.learned.vendors[1] == nil and _G.TorporSimDB.learned.vendors[R.VENDORS_MAX + 20], "oldest dropped")
    local items = {}
    for i = 1, R.ITEMS_MAX + 30 do items[i] = { 100 + (i % 99), 1 } end
    ns, R = setup()
    R.LearnMerchant(api({ items = items }), 1)
    local n = 0
    for _ in pairs(_G.TorporSimDB.learned.vendors[4567].items) do n = n + 1 end
    assert(n <= R.ITEMS_MAX)
end

function T.test_learn_merchant_ignores_non_creature_and_empty()
    local ns, R = setup()
    eq(R.LearnMerchant(api({ guid = "Player-1-2" }), 1), 0)
    eq(R.LearnMerchant(api({ items = {} }), 1), 0)
    assert(_G.TorporSimDB.learned == nil or next(_G.TorporSimDB.learned.vendors or {}) == nil)
end

function T.test_learn_trainer_spot_and_teach_range()
    local ns, R = setup()
    local a = api({})
    a.UnitClass = function() return "Shaman", "SHAMAN" end
    local svc = { { level = 4 }, { level = 20 }, { level = 12 } }
    eq(R.LearnTrainer(a, svc, 5), true)
    local t = _G.TorporSimDB.learned.trainers.SHAMAN
    eq(#t, 1); eq(t[1].npcId, 4567); eq(t[1].maxLevel, 20); eq(t[1].zone, "Stormwind City"); eq(t[1].x, 42.5)
    R.LearnTrainer(a, { { level = 28 } }, 6) -- same trainer again: updated, not duplicated
    eq(#_G.TorporSimDB.learned.trainers.SHAMAN, 1); eq(_G.TorporSimDB.learned.trainers.SHAMAN[1].maxLevel, 28)
end

function T.test_learn_quest_gear_rewards()
    local ns, R = setup()
    local a = api({})
    a.GetQuestID = function() return 777 end
    a.GetNumQuestChoices = function() return 2 end
    a.GetNumQuestRewards = function() return 1 end
    a.GetQuestItemLink = function(kind, i) local ids = { choice = { 101, 900 }, reward = { 102 } }; return "|Hitem:" .. ids[kind][i] .. "::|h[x]|h" end
    a.UnitLevel = function() return 12 end
    eq(R.LearnQuest(a, 50), 2)
    local q = _G.TorporSimDB.learned.quests[777]
    eq(q.rewards[1], 101); eq(q.rewards[2], 102); eq(#q.rewards, 2); eq(q.lvl, 12)
    eq(R.LearnQuest({}, 1), 0, "nothing without the APIs")
end

function T.test_john_tools_read_learned_facts()
    local ns, R = setup()
    R.LearnMerchant(api({}), 1000)
    local TL = ns.Tools
    local res = TL.Call("rep.sold_where", { item = 101 })
    assert(res.ok, tostring(res.err))
    eq(#res.r.vendors, 1, "one vendor sells it"); eq(res.r.vendors[1].price, 5000)
    local r2 = TL.Call("rep.learned", {})
    assert(r2.ok, tostring(r2.err))
    eq(r2.r.vendors, 1)
    eq(TL.reg["rep.sold_where"].kind, "read")
end

function T.test_sold_where_and_summary_values()
    local ns, R = setup()
    R.LearnMerchant(api({}), 1000)
    local w = R.SoldWhere(101)
    eq(#w, 1); eq(w[1].price, 5000); eq(w[1].zone, "Stormwind City")
    eq(#R.SoldWhere(555), 0)
    local s = R.LearnedSummary()
    eq(s.vendors, 1); eq(s.items, 2)
end

return T
