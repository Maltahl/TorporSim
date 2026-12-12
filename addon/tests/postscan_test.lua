-- F378 post scan by group (spec tsm-ah-auctioning.md A3/A4): the pure price rule (AuctionTools.PostRule, one test per step), the
-- scan (one SendSellSearchQuery per grouped bag item, throttle, dropped retry), rows with reason/deposit/net in the one Sell list,
-- Post = one PostItem/PostCommodity per click, Skip, the 'Post next' key binding and John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load()
    Mock.reset()
    _G.print = function() end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil -- the rules and the engine need no frames
    local ns = Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell")
    _G.CreateFrame = cf
    return ns
end
local function op(over) local G = load().Groups; local o = {}; for k, v in pairs(G.DEFAULTS.auction) do o[k] = v end; for k, v in pairs(over or {}) do o[k] = v end; return o end
local V = { min = 100, normal = 300, max = 500, undercut = 1 }
local function rule(o, list, ctx, v)
    local A = _G.TorporSim.AuctionTools
    ctx = ctx or {}
    ctx.bags = ctx.bags or 10
    if ctx.commodity == nil then ctx.commodity = true end
    return A.PostRule(o, v or V, list or {}, ctx)
end

---------------------------------------------------------------- A3, one per step
function T.test_rule_no_competition_posts_normal()
    local r = rule(op())
    eq(r.post, true); eq(r.price, 300); eq(r.reason, "no competition"); eq(r.count, 1); eq(r.each, 10, "a commodity posts its whole quantity")
end
function T.test_rule_undercuts_lowest()
    local r = rule(op(), { { unit = 250, qty = 5 }, { unit = 260, qty = 1 } })
    eq(r.price, 249); assert(r.reason:find("undercut", 1, true), r.reason)
end
function T.test_rule_leaves_out_ours_and_whitelist()
    local r = rule(op(), { { unit = 150, qty = 1, mine = true }, { unit = 160, qty = 1, seller = "Bob" }, { unit = 250, qty = 1, seller = "Eve" } },
        { white = { bob = true } })
    eq(r.price, 249, "our 150 and Bob's 160 are not competitors")
end
function T.test_rule_whitelist_matched()
    local r = rule(op({ undercut = "0" }), { { unit = 200, qty = 1, seller = "Bob" } }, { white = { bob = true } }, { min = 100, normal = 300, max = 500, undercut = 0 })
    eq(r.price, 300, "only a friend lists it: nobody to undercut, normal")
end
function T.test_rule_ignore_short()
    local r = rule(op({ ignoreShort = 2 }), { { unit = 150, qty = 1, left = 1800 }, { unit = 250, qty = 1, left = 86400 } })
    eq(r.price, 249, "the 30-minute auction is ignored")
end
function T.test_rule_copper_step_silver()
    local r = rule(op(), { { unit = 25050, qty = 1 } }, { step = 100 }, { min = 100, normal = 30000, max = 50000, undercut = 1 })
    eq(r.price, 25000, "rounded down to a whole silver")
end
function T.test_rule_below_min_choices()
    local list = { { unit = 80, qty = 1 } }
    local r = rule(op({ belowMin = "skip" }), list)
    eq(r.post, false); eq(r.reason, "below min: not posted"); eq(r.count, 0)
    r = rule(op({ belowMin = "min" }), list); eq(r.post, true); eq(r.price, 100); assert(r.reason:find("^posted at min"), r.reason)
    r = rule(op({ belowMin = "normal" }), list); eq(r.price, 300); assert(r.reason:find("^posted at normal"), r.reason)
    r = rule(op({ belowMin = "ignore" }), { { unit = 80, qty = 1 }, { unit = 200, qty = 1 } }); eq(r.price, 199, "listings under min ignored")
    r = rule(op({ belowMin = "ignore" }), list); eq(r.price, 300, "only listings under min: no competition")
end
function T.test_rule_above_max_choices()
    local list = { { unit = 900, qty = 1 } }
    local r = rule(op({ aboveMax = "max" }), list); eq(r.price, 500); assert(r.reason:find("^posted at max"), r.reason)
    r = rule(op({ aboveMax = "normal" }), list); eq(r.price, 300)
    r = rule(op({ aboveMax = "min" }), list); eq(r.price, 100)
    r = rule(op({ aboveMax = "skip" }), list); eq(r.post, false); eq(r.reason, "above max: not posted")
end
function T.test_rule_already_lowest()
    local r = rule(op({ postCap = 2 }), { { unit = 200, qty = 1, mine = true }, { unit = 250, qty = 1 } }, { own = { 200 } })
    eq(r.price, 200); eq(r.reason, "already lowest")
end
function T.test_rule_post_cap_counts_existing()
    local r = rule(op({ postCap = 3 }), {}, { commodity = false, bags = 5, own = { 300, 300, 900 } })
    eq(r.count, 1, "cap 3 minus two of ours at <= 300")
    r = rule(op({ postCap = 2 }), {}, { commodity = false, bags = 5, own = { 300, 250 } })
    eq(r.post, false); eq(r.reason, "post cap reached")
    r = rule(op({ postCap = 0 }), {}, { commodity = false, bags = 5, own = { 300 } })
    eq(r.count, 5, "cap 0 = off: every item one auction")
end
function T.test_rule_keep()
    local r = rule(op({ keep = 4 }), {}, { bags = 10 })
    eq(r.each, 6)
    r = rule(op({ keep = 10 }), {}, { bags = 10 })
    eq(r.post, false); assert(r.reason:find("^nothing to post"), r.reason)
end
function T.test_rule_max_expires()
    local r = rule(op({ maxExpires = 3 }), {}, { expires = 3 })
    eq(r.post, false); assert(r.reason:find("expired 3 times", 1, true), r.reason)
    eq(rule(op({ maxExpires = 3 }), {}, { expires = 2 }).post, true)
end
function T.test_rule_bid_pct_items_only()
    local r = rule(op({ bidPct = 80 }), {}, { commodity = false, bags = 1 })
    eq(r.bid, 240)
    eq(rule(op({ bidPct = 80 }), {}, { commodity = true }).bid, nil, "commodities have no bid")
    eq(rule(op(), {}, { commodity = false, bags = 1 }).bid, nil, "100 % = buyout only")
end
function T.test_rule_no_price_data()
    local r = rule(op(), {}, {}, { min = nil, normal = 300, max = 500, undercut = 0 })
    eq(r.post, false); eq(r.reason, "min has no value")
end

---------------------------------------------------------------- the scan (A4)
local function fakeAH(ns, items)
    -- items[id] = { commodity = bool, list = { {unitPrice/buyoutAmount, quantity, owners, timeLeftSeconds} } }
    local st = { sent = {}, ready = true, posted = {} }
    _G.C_AuctionHouse = {
        IsThrottledMessageSystemReady = function() return st.ready end,
        MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
        SendSellSearchQuery = function(key) st.sent[#st.sent + 1] = key.itemID end,
        GetNumCommoditySearchResults = function(id) return #(items[id] and items[id].list or {}) end,
        GetCommoditySearchResultInfo = function(id, i) return items[id].list[i] end,
        GetNumItemSearchResults = function(key) return #(items[key.itemID] and items[key.itemID].list or {}) end,
        GetItemSearchResultInfo = function(key, i) return items[key.itemID].list[i] end,
        GetItemKeyInfo = function(key) return { isCommodity = items[key.itemID] and items[key.itemID].commodity } end,
        SupportsCopperValues = function() return true end,
        CalculateCommodityDeposit = function(_, _, q) return 10 * q end,
        GetOwnedAuctions = function() return {} end,
        PostCommodity = function(_, dur, q, unit) st.posted[#st.posted + 1] = { c = true, dur = dur, q = q, unit = unit } end,
        PostItem = function(_, dur, q, bid, buy) st.posted[#st.posted + 1] = { c = false, dur = dur, q = q, bid = bid, buy = buy } end,
        GetItemCommodityStatus = function() return st.commodity and 2 or 1 end,
    }
    _G.Enum = _G.Enum or {}
    _G.Enum.ItemCommodityStatus = { Item = 1, Commodity = 2 }
    _G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
    ns.AH = ns.AH or {}
    ns.AH.open, ns.AH.openKey = true, "Alliance"
    return st
end
local function setup(bags)
    local ns = load()
    local G = ns.Groups
    G.Create("Herbs/Classic"); G.Create("Ore")
    G.SaveOp("auction", "Herbs", { min = "1s", normal = "3s", max = "5s", undercut = "1c" })
    G.SetOp("Herbs", "auction", "Herbs"); G.SetOp("Ore", "auction", "Herbs")
    G.Add("Herbs/Classic", 2447); G.Add("Ore", 2770)
    ns.Sell.ReadBags = function() return bags or { [2447] = { id = 2447, qty = 20, bag = 0, slot = 1 }, [2770] = { id = 2770, qty = 5, bag = 0, slot = 2 }, [118] = { id = 118, qty = 3, bag = 0, slot = 3 } } end
    return ns
end

function T.test_scan_sends_one_query_per_grouped_item()
    local ns = setup()
    local S = ns.Sell
    local st = fakeAH(ns, { [2447] = { commodity = true, list = { { unitPrice = 250, quantity = 40, numOwnerItems = 0, owners = { "Eve" } } } } })
    eq(S.PostScanStart(), 2, "two grouped items in the bags; 118 is in the base group")
    eq(#st.sent, 1, "one query in flight at a time"); eq(st.sent[1], 2447)
    S.OnScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    eq(#st.sent, 2); eq(st.sent[2], 2770)
    local r = S.scan.rows[2447]
    eq(r.price, 249); eq(r.qty, 20); assert(r.reason:find("undercut", 1, true))
    eq(r.deposit, 200, "CalculateCommodityDeposit"); eq(r.net, 249 * 20 - math.floor(249 * 20 * 0.05) - 200)
    S.OnScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
    eq(S.scan.rows[2770].reason, "no competition"); eq(S.scan.rows[2770].price, 300)
    eq(S.scan.left, 0)
end
function T.test_scan_by_group_and_throttle()
    local ns = setup()
    local S = ns.Sell
    local st = fakeAH(ns, {})
    st.ready = false
    eq(S.PostScanStart("Herbs"), 1, "Herbs and its sub-groups only")
    eq(#st.sent, 0, "waits for the throttle")
    st.ready = true
    S.OnScanEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eq(st.sent[1], 2447)
    S.OnScanEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    eq(st.sent[2], 2447, "a dropped query is sent again once")
end
function T.test_scan_rows_join_the_sell_list()
    local ns = setup()
    local S = ns.Sell
    fakeAH(ns, { [2447] = { commodity = true, list = { { unitPrice = 50, quantity = 1, numOwnerItems = 0 } } } })
    S.PostScanStart()
    S.OnScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    S.OnScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
    local rows = { S.Row({ id = 2447, qty = 20, vendor = 1 }, { price = 70 }), S.Row({ id = 2770, qty = 5, vendor = 1 }, { price = 70 }), S.Row({ id = 118, qty = 3, vendor = 1 }, { price = 70 }) }
    S.ApplyScan(rows)
    eq(rows[1].held, "below min: not posted"); eq(S.Listable(rows[1]), false, "not posted rows never post")
    eq(rows[2].price, 300); eq(rows[2].reason, "no competition")
    eq(rows[3].reason, nil, "ungrouped rows keep PriceRule")
    S.SortRows(rows, "net", true)
    eq(rows[3].id, 2447, "held rows sort to the bottom")
    eq(S.Next(rows).id, 2770)
end
function T.test_post_is_one_call_per_click()
    local ns = setup()
    local S = ns.Sell
    local st = fakeAH(ns, { [2770] = { commodity = false, list = {} } })
    ns.FindInBags = function() return 0, 2 end
    ns.PriceRule = nil
    ns.Groups.SaveOp("auction", "Herbs", { postCap = 0, bidPct = 50, duration = 3 })
    _G.C_Item = { GetItemCount = function() return 5 end }
    S.PostScanStart("Ore")
    S.OnScanEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2770 })
    local r = S.Row({ id = 2770, qty = 5, vendor = 1 }, { price = 70 })
    S.ApplyScan({ r })
    eq(r.qty, 5, "five auctions of one")
    local q = {}
    assert(S.ListRow(q, r, { post = function(x) return ns.AuctionTools.SellAll(x.id, S.PostOpts(x)) end }))
    eq(#st.posted, 1, "one click, one PostItem"); eq(st.posted[1].q, 1); eq(st.posted[1].buy, 300); eq(st.posted[1].bid, 150); eq(st.posted[1].dur, 3)
    S.OnResult(q, true)
    eq(r.qty, 4, "the row goes down by one")
end
function T.test_skip_and_post_next_binding()
    local ns = setup()
    local S = ns.Sell
    local f = io.open((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/Bindings.xml")
    assert(f, "Bindings.xml ships with the addon")
    local x = f:read("*a"); f:close()
    assert(x:find('name="TORPORSIM_POST_NEXT"', 1, true) and x:find("TorporSim_PostNext()", 1, true), "the Post next binding")
    eq(type(_G.TorporSim_PostNext), "function")
    assert(_G.BINDING_NAME_TORPORSIM_POST_NEXT)
    local clicked = 0
    S.page = { PostNext = function() clicked = clicked + 1 end }
    _G.TorporSim_PostNext()
    eq(clicked, 1, "the key does what the button does")
    local r = { id = 1, price = 1, qty = 1 }
    S.Skip(r); eq(S.Listable(r), false)
end
function T.test_john_tools()
    local ns = setup()
    local S, TL = ns.Sell, ns.Tools
    fakeAH(ns, {})
    S.RegisterTools()
    local r = TL.Call("postscan.start", { group = "Ore" })
    assert(r.ok, tostring(r.err)); eq(r.r.items, 1)
    S.OnScanEvent("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 2770 })
    r = TL.Call("postscan.rows", {})
    eq(r.r[1].id, 2770); eq(r.r[1].price, 300)
    r = TL.Call("postscan.skip_item", { item = 2770 })
    eq(r.r.ok, true); eq(S.scan.rows[2770].skipped, true)
    eq(TL.reg["postscan.post_next"].kind, "prepare", "posting is the player's click")
end
function T.test_rule_already_lowest_never_under_min()
    local r = rule(op({ postCap = 5 }), { { unit = 250, qty = 1 } }, { own = { 80 } })
    eq(r.price, 249, "our old 80c auction sits under min: undercut the competitor, never repost at 80")
end
function T.test_scan_moves_on_when_a_search_fails_or_goes_unanswered()
    local ns = setup()
    local S = ns.Sell
    local st = fakeAH(ns, {})
    local timers = {}
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    local send = _G.C_AuctionHouse.SendSellSearchQuery
    _G.C_AuctionHouse.SendSellSearchQuery = function() error("bad key") end
    S.PostScanStart()
    eq(S.scan.inflight, nil, "a search that errors is not left in flight")
    _G.C_AuctionHouse.SendSellSearchQuery = send
    S.PostScanStart()
    eq(st.sent[1], 2447)
    local first = #timers
    timers[first]() -- no answer: retried once
    eq(st.sent[2], 2447)
    timers[first]() -- the first send's timer again: stale, the retry keeps its own 10 s
    eq(#st.sent, 2)
    timers[#timers]() -- still no answer: skipped, the next item goes out
    eq(st.sent[3], 2770)
end
return T
