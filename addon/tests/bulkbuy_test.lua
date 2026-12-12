-- F269 bulk buy past one stack: pure plan (whole bundles, max-stack calls, caps), the click-run buy, and the John prepare tool.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local KEYS = { "BuyMerchantItem", "GetMerchantItemMaxStack", "GetMoney", "GetMerchantItemInfo", "GetMerchantNumItems", "InCombatLockdown",
    "MerchantFrame", "GetContainerNumFreeSlots", "GetMerchantItemID", "print" }
local function guard(f) -- other suites share _G: put back what a test touched
    return function()
        local was = {}
        for _, k in ipairs(KEYS) do was[k] = _G[k] end
        local ok, e = pcall(f)
        for _, k in ipairs(KEYS) do _G[k] = was[k] end
        if not ok then error(e, 0) end
    end
end
local function load()
    Mock.reset()
    _G.print = function() end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "Tools")
    _G.CreateFrame = cf
    return ns
end

function T.test_plan_single_items_split_at_max_stack()
    local S = load().Sell
    local p = S.BulkPlan({ want = 50, bundle = 1, maxStack = 20, price = 10, money = 1e6, room = 1e6 })
    eq(#p.calls, 3); eq(p.calls[1], 20); eq(p.calls[3], 10); eq(p.items, 50); eq(p.cost, 500)
end

function T.test_plan_caps_by_gold_room_and_stock()
    local S = load().Sell
    local p = S.BulkPlan({ want = 50, bundle = 1, maxStack = 20, price = 10, money = 235, room = 1e6 })
    eq(p.items, 23, "gold"); eq(p.cap, "gold")
    p = S.BulkPlan({ want = 50, bundle = 1, maxStack = 20, price = 10, money = 1e6, room = 30 })
    eq(p.items, 30, "room"); eq(p.cap, "room")
    p = S.BulkPlan({ want = 50, bundle = 1, maxStack = 20, price = 10, money = 1e6, room = 1e6, avail = 7 })
    eq(p.items, 7, "stock"); eq(p.cap, "stock")
end

function T.test_plan_bundles_whole_one_call_per_bundle()
    local S = load().Sell
    -- sold 5 at a time: 23 wanted -> 4 bundles (20 items); price is per bundle
    local p = S.BulkPlan({ want = 23, bundle = 5, maxStack = 20, price = 50, money = 1e6, room = 1e6 })
    eq(#p.calls, 4); eq(p.calls[1], 1); eq(p.items, 20); eq(p.cost, 200)
    p = S.BulkPlan({ want = 23, bundle = 5, maxStack = 20, price = 50, money = 120, room = 1e6 })
    eq(#p.calls, 2, "gold for two bundles")
    eq(#S.BulkPlan({ want = 3, bundle = 5, maxStack = 20, price = 50, money = 1e6, room = 1e6 }).calls, 0, "less than a bundle")
end

function T.test_plan_bounds_calls_and_refuses_junk()
    local S = load().Sell
    local p = S.BulkPlan({ want = 1e6, bundle = 1, maxStack = 1, price = 1, money = 1e9, room = 1e9 })
    assert(#p.calls <= S.BULK_CALLS, "bounded per click")
    eq(#S.BulkPlan({ want = -4, bundle = 1, maxStack = 20, price = 1, money = 10, room = 10 }).calls, 0)
    eq(#S.BulkPlan({}).calls, 0)
    eq(#S.BulkPlan({ want = 5, ext = true, bundle = 1, maxStack = 20, price = 1, money = 10, room = 10 }).calls, 0, "extended cost keeps the game's popup")
end

function T.test_buy_runs_calls_out_of_combat_only()
    local ns = load()
    local S = ns.Sell
    local seen = {}
    _G.BuyMerchantItem = function(i, q) seen[#seen + 1] = i .. ":" .. q end
    _G.GetMerchantItemMaxStack = function() return 20 end
    _G.GetMoney = function() return 1e6 end
    _G.GetMerchantItemInfo = function() return "Thing", "t", 10, 1, -1, true, true, nil end
    _G.GetMerchantNumItems = function() return 3 end
    _G.InCombatLockdown = function() return true end
    eq(S.BulkBuy(2, 45, { room = 1e6 }), false, "combat refuses")
    eq(#seen, 0)
    _G.InCombatLockdown = function() return false end
    local spent = S.BulkBuy(2, 45, { room = 1e6 })
    eq(table.concat(seen, ","), "2:20,2:20,2:5"); eq(spent, 450)
end

function T.test_tool_is_prepare_only_and_click_buys()
    local ns = load()
    local TL = ns.Tools
    local d = TL.reg["sell.buy_bulk"]
    assert(d, "registered"); eq(d.kind, "prepare")
    local seen = 0
    _G.BuyMerchantItem = function() seen = seen + 1 end
    _G.GetMerchantItemMaxStack = function() return 20 end
    _G.GetMoney = function() return 1e6 end
    _G.GetMerchantItemInfo = function() return "Thing", "t", 10, 1, -1, true, true, nil end
    _G.GetMerchantNumItems = function() return 3 end
    _G.InCombatLockdown = function() return false end
    _G.GetContainerNumFreeSlots = function() return 10 end
    _G.GetMerchantItemID = function() return 4540 end
    _G.MerchantFrame = { IsShown = function() return true end }
    local r = TL.Call("sell.buy_bulk", { index = 1, qty = 40 })
    assert(r.ok, r.err); eq(seen, 0, "nothing bought by the tool call")
    assert(TL.Click(1)); eq(seen, 2, "the click buys")
    assert(not TL.Call("sell.buy_bulk", { index = 1, qty = 0 }).ok, "bounds")
    _G.MerchantFrame = nil
end
for k, f in pairs(T) do T[k] = guard(f) end
return T
