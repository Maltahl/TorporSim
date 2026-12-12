-- F268 restock reminder + one-click buy (Sell.lua merchant strip + John tools): highest-rank reagent per spell family, bundle
-- rounding, the gold floor, ONE purchase per click, John tools that never leak gold or names.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimCharDB = nil
    _G.time = function() return 100 * 86400 end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "Tools")
    _G.CreateFrame = cf
    return ns.Sell, ns
end

function T.test_restock_highest_rank_sets_reagent()
    local S = load()
    local fam = S.RESTOCK_FAMILIES.priest[1]
    local lo, hi = fam.ranks[1], fam.ranks[#fam.ranks]
    assert(lo.item ~= hi.item, "the family's ranks use different reagents")
    local function want(known) return S.RestockWanted({ class = "priest", known = function(id) return known[id] end, own = {} }) end
    local w = want({ [lo.spell] = true })
    eq(#w, 1); eq(w[1].id, lo.item, "rank 1 known: rank 1 reagent")
    w = want({ [lo.spell] = true, [hi.spell] = true })
    eq(#w, 1, "one reagent per family"); eq(w[1].id, hi.item, "highest known rank wins"); eq(w[1].want, hi.want)
    eq(#want({}), 0, "no spell known: nothing short")
    eq(#S.RestockWanted({ class = "warrior", known = function() return true end, own = {} }), 0)
end

function T.test_restock_own_list_and_short()
    local S = load()
    local w = S.RestockWanted({ class = "warrior", known = function() return false end, own = { [159] = 20, [8] = 0 } })
    eq(#w, 1, "a 0 wanted entry is off"); eq(w[1].id, 159); eq(w[1].want, 20)
    local short = S.RestockShort(w, function(id) return id == 159 and 5 or 0 end)
    eq(short[1].short, 15)
    eq(#S.RestockShort(w, function() return 20 end), 0, "full: not short")
end

function T.test_restock_bundle_rounds_up()
    local S = load()
    -- 12 short, sold 5 to a bundle: 15 items = 3 bundles; max stack 20 -> one purchase of 15
    local p = S.RestockPlan({ { id = 7, short = 12 } }, { { index = 3, id = 7, price = 10, bundle = 5, maxStack = 20 } }, 1e9, 0)
    eq(#p, 1); eq(p[1].index, 3); eq(p[1].qty, 15); eq(p[1].cost, 30, "price is per bundle")
    -- 45 short, max stack 20: purchases of max-stack size, the last smaller
    p = S.RestockPlan({ { id = 7, short = 45 } }, { { index = 1, id = 7, price = 1, bundle = 1, maxStack = 20 } }, 1e9, 0)
    eq(#p, 3); eq(p[1].qty, 20); eq(p[2].qty, 20); eq(p[3].qty, 5)
    eq(#S.RestockPlan({ { id = 8, short = 5 } }, { { index = 1, id = 7, price = 1, bundle = 1, maxStack = 20 } }, 1e9, 0), 0, "vendor lacks it")
    -- extended cost rows are never bought with gold
    eq(#S.RestockPlan({ { id = 7, short = 5 } }, { { index = 1, id = 7, price = 1, bundle = 1, maxStack = 20, extended = true } }, 1e9, 0), 0)
end

function T.test_restock_stops_at_gold_floor()
    local S = load()
    local rows = { { index = 1, id = 7, price = 100, bundle = 1, maxStack = 20 } }
    local p = S.RestockPlan({ { id = 7, short = 40 } }, rows, 3000, 1500)
    eq(#p, 1, "second purchase would cross the floor"); eq(p[1].qty, 15, "a purchase is trimmed to what stays above the floor")
    eq(#S.RestockPlan({ { id = 7, short = 40 } }, rows, 1500, 1500), 0, "already at the floor")
end

function T.test_restock_buy_one_purchase_per_click()
    local S = load()
    local calls = {}
    _G.BuyMerchantItem = function(i, q) calls[#calls + 1] = { i, q } end
    local env = { merchant = true, combat = false, money = 1e6 }
    local plan = { { index = 1, id = 7, qty = 20, cost = 20 }, { index = 1, id = 7, qty = 20, cost = 20 } }
    local ok = S.RestockBuy(plan, env)
    assert(ok); eq(#calls, 1, "ONE BuyMerchantItem per click, never a loop"); eq(calls[1][2], 20)
    eq(S.restockSpent, 20, "spent is what the purchase cost, not GetMoney")
    env.merchant = false
    eq(S.RestockBuy(plan, env), false); eq(#calls, 1, "no merchant: no buy")
    env.merchant, env.combat = true, true
    eq(S.RestockBuy(plan, env), false); eq(#calls, 1, "no buy in combat")
    eq(S.RestockBuy({}, { merchant = true }), false, "nothing to buy")
    _G.BuyMerchantItem = nil
end

function T.test_restock_tools_register_and_never_leak()
    local S, ns = load()
    local TL = ns.Tools
    S.RegisterTools()
    local def = TL.reg["sell.restock_list"]
    assert(def and def.kind == "read")
    assert(TL.reg["sell.restock_set"] and TL.reg["sell.restock_set"].kind == "action")
    local b = TL.reg["sell.restock_buy"]
    assert(b and b.kind == "prepare", "a buy is a prepared button only")
    local rr = TL.Call("sell.restock_set", { item = 159, wanted = 20 }); assert(rr.ok, tostring(rr.err))
    eq(_G.TorporSimCharDB.sell.restock[159], 20)
    local r = TL.Call("sell.restock_list", {})
    assert(r.ok)
    local s = ns.Json.encode(r.r)
    assert(not s:find("gold") and not s:find("money") and not s:find("cost"), "no gold in a John result: " .. s)
    assert(not TL.Call("sell.restock_set", { item = 159, wanted = 5000 }).ok, "bounded")
    S.restockEnv = { merchant = false }
    local c = TL.Call("sell.restock_buy", {})
    assert(not c.ok or c.err == nil)
    S.RegisterTools() -- idempotent
end

function T.test_restock_second_click_is_locked_and_pending_counts()
    local S = load()
    local n = 0
    _G.BuyMerchantItem = function() n = n + 1 end
    local plan = { { index = 1, id = 7, qty = 20, cost = 20 } }
    local env = { merchant = true, combat = false, money = 1000, floor = 0, now = 10 }
    assert(S.RestockBuy(plan, env))
    env.now = 10.2
    eq(S.RestockBuy(plan, env), false, "a second click inside the lock buys nothing"); eq(n, 1)
    local short = S.RestockPendingShort({ { id = 7, short = 20 } }, 10.2)
    eq(#short, 0, "bought quantity is pending until the bags show it")
    eq(S.RestockPendingCost(10.2), 20); eq(S.RestockPendingCost(20), 0, "pending expires")
    S.restockPend = {}
    env.now = 30; env.money = 100; env.floor = 90
    eq(S.RestockBuy({ { index = 1, id = 7, qty = 20, cost = 20 } }, env), false, "would end below the floor")
    eq(n, 1)
    _G.BuyMerchantItem = nil
end

function T.test_restock_john_cannot_drain_gold()
    local S, ns = load()
    local TL = ns.Tools
    S.RegisterTools()
    eq(#S.RestockGate({ { id = 5, short = 9, why = "own" }, { id = 6, short = 9, why = "class" } }, 0), 1, "no floor: own entries are not bought")
    eq(#S.RestockGate({ { id = 5, short = 9, why = "own" } }, 5000), 1)
    for i = 1, 60 do TL.Call("sell.restock_set", { item = 1000 + i, wanted = 5 }) end
    local c = 0
    for _ in pairs(_G.TorporSimCharDB.sell.restock) do c = c + 1 end
    assert(c <= 50, "own list is capped: " .. c)
    eq(TL.Call("sell.restock_set", { item = 3, wanted = 0.4 }).ok, true)
    eq(_G.TorporSimCharDB.sell.restock[3], nil, "fractional wanted under 1 removes")
    local bought = {}
    _G.BuyMerchantItem = function(i, q) bought[#bought + 1] = q end
    S.restockEnv = { merchant = true, now = 50, money = 1e6, floor = 0 }
    S.PreparedPlan = function() return { { index = 1, id = 7, qty = 20, cost = 20, name = "Holy Candle" } } end
    local r = TL.Call("sell.restock_buy", {})
    assert(r.ok and r.r.prepared:find("Holy Candle") and r.r.prepared:find("20"), "label names item and count: " .. tostring(r.r and r.r.prepared))
    S.PreparedPlan = function() return { { index = 1, id = 8, qty = 20, cost = 20 } } end
    TL.Click(1)
    eq(#bought, 0, "the plan changed since the button was made: no buy")
    _G.BuyMerchantItem = nil
end

function T.test_restock_second_stack_still_offered_after_bag_count_rises()
    local S = load()
    _G.BuyMerchantItem = function() end
    local env = { merchant = true, combat = false, money = 1e6, floor = 0, now = 10, count = function() return 0 end }
    assert(S.RestockBuy({ { index = 1, id = 7, qty = 20, cost = 20 } }, env))
    -- the bags now hold the first stack: 20 of 40 still short; the pending 20 must not be taken off again
    local short = S.RestockPendingShort({ { id = 7, short = 20 } }, 10.5, function() return 20 end)
    eq(#short, 1, "the strip still offers the second stack"); eq(short[1].short, 20)
    -- before the bags catch up the same 40-short reads as 20 left
    local s2 = load()
    _G.BuyMerchantItem = function() end
    assert(s2.RestockBuy({ { index = 1, id = 7, qty = 20, cost = 20 } }, env))
    eq(s2.RestockPendingShort({ { id = 7, short = 40 } }, 10.5, function() return 0 end)[1].short, 20)
    _G.BuyMerchantItem = nil
end

function T.test_restock_player_only_setters()
    local S = load()
    eq(S.RestockFloor(), 0)
    assert(S.RestockSlash("floor 5"):find("5"), "floor set in gold")
    eq(S.RestockFloor(), 50000, "gold to copper, one shared reader")
    S.RestockSlash("ammo 200"); eq(_G.TorporSimCharDB.sell.restockAmmo, 200)
    S.RestockSlash("ammo 0"); eq(_G.TorporSimCharDB.sell.restockAmmo, nil, "0 turns ammo off")
    S.RestockSlash("floor x"); eq(S.RestockFloor(), 50000, "junk input changes nothing")
    S.RestockSlash("floor 0"); eq(S.RestockFloor(), 0)
end

function T.test_restock_two_clicks_one_purchase_landed()
    local S = load()
    _G.BuyMerchantItem = function() end
    local env = { merchant = true, combat = false, money = 1e6, floor = 0, now = 10, count = function() return 0 end }
    local plan = { { index = 1, id = 7, qty = 20, cost = 20 } }
    assert(S.RestockBuy(plan, env)); env.now = 11
    assert(S.RestockBuy(plan, env), "the second click, past the lock, before the first landed")
    -- one purchase landed: 20 in the bags. The second stays pending: 40 short means 20 still to buy, not 40
    local short = S.RestockPendingShort({ { id = 7, short = 40 } }, 11.5, function() return 20 end)
    eq(short[1] and short[1].short, 20, "second purchase still pending")
    eq(#S.restockPend, 1)
    eq(#S.RestockPendingShort({ { id = 7, short = 20 } }, 11.6, function() return 40 end), 1, "both landed: real short only")
    eq(#S.restockPend, 0)
    _G.BuyMerchantItem = nil
end

function T.test_restock_floor_gold_cap_and_print()
    local S = load()
    S.RestockSlash("floor 99999999")
    eq(S.RestockFloor(), 1e7 * 10000, "gold capped at 10 million")
    assert(S.RestockSlash("floor 1.5"):find("1.50"), "printed with two decimals")
    eq(S.RestockFloor(), 15000)
end
return T
