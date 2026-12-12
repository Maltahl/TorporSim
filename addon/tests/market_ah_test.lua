-- 4.20 market-ah (F187-F190, F200 and the legacy AH API bug): AuctionTools / Sell with a fake Forever client. Forever has only
-- C_AuctionHouse: GetAuctionItemInfo / GetNumAuctionItems / QueryAuctionItems / StartAuction are absent (spec naowh-market-watch).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local DAY = 86400
local NOW = 100 * DAY
local function load()
    Mock.reset()
    _G.time = function() return NOW end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell")
    _G.CreateFrame = cf
    _G.GetAuctionItemInfo, _G.GetNumAuctionItems, _G.QueryAuctionItems, _G.StartAuction = nil, nil, nil, nil
    return ns
end
local function quiet(f) local p = _G.print; local said = {}; _G.print = function(s) said[#said + 1] = s end; local ok, e = pcall(f); _G.print = p; assert(ok, e); return said end

---------------------------------------------------------------- the legacy API bug
function T.test_deals_read_the_c_auctionhouse_browse_results()
    local ns = load()
    local A, M = ns.AuctionTools, ns.Market
    M.Series = function(id) return id end
    M.Stats = function(id) return ({ [10] = { ma30 = 100 }, [11] = { ma30 = 100 } })[id] end
    _G.C_AuctionHouse = { GetBrowseResults = function() return {
        { itemKey = { itemID = 10 }, minPrice = 50, totalQuantity = 3 },
        { itemKey = { itemID = 11 }, minPrice = 95, totalQuantity = 1 } } end }
    local d = A.Deals(70)
    eq(#d, 1, "one deal under 70% of the median"); eq(d[1].id, 10); eq(d[1].unit, 50); eq(d[1].pct, 50)
    _G.C_AuctionHouse = nil
end

function T.test_shop_next_never_calls_the_legacy_query()
    local ns = load()
    local A = ns.AuctionTools
    local legacy, sent = false, nil
    _G.QueryAuctionItems = function() legacy = true end
    _G.AuctionHouseFrame = nil
    _G.C_AuctionHouse = { SendBrowseQuery = function(q) sent = q end }
    A.ShopList = function() return { "Linen Cloth" } end
    quiet(function() A.ShopNext() end)
    assert(not legacy, "QueryAuctionItems is absent on Forever")
    eq(sent and sent.searchString, "Linen Cloth")
    _G.C_AuctionHouse, _G.QueryAuctionItems = nil, nil
end

function T.test_shop_next_drives_our_browse_page()
    local ns = load()
    local A = ns.AuctionTools
    local got, opened
    ns.Browse = { Search = function(q) got = q.text; return true end }
    ns.UI = { Open = function(k) opened = k end }
    _G.AuctionHouseFrame = { SearchBar = { SearchBox = { SetText = function() error("not Blizzard's search bar") end }, StartSearch = function() end } }
    A.ShopList = function() return { "Linen Cloth" } end
    quiet(function() A.ShopNext() end)
    eq(got, "Linen Cloth"); eq(opened, "browse")
    _G.AuctionHouseFrame, ns.Browse, ns.UI = nil, nil, nil
end

function T.test_owned_skips_sold_auctions_and_has_no_legacy_branch()
    local ns = load()
    local A = ns.AuctionTools
    _G.GetNumAuctionItems = function() return 1 end
    _G.GetAuctionItemInfo = function() return "x", nil, 1, nil, nil, nil, nil, nil, nil, 100, nil, nil, nil, nil, nil, 0, 7 end
    eq(#A.Owned(), 0, "no C_AuctionHouse: nothing (the legacy owner list does not exist on Forever)")
    _G.C_AuctionHouse = { GetOwnedAuctions = function() return {
        { auctionID = 1, itemKey = { itemID = 7 }, quantity = 1, buyoutAmount = 100, status = 0 },
        { auctionID = 2, itemKey = { itemID = 7 }, quantity = 1, buyoutAmount = 100, status = 1 } } end }
    local o = A.Owned()
    eq(#o, 1, "a sold auction cannot be cancelled"); eq(o[1].ref, 1)
    _G.C_AuctionHouse, _G.GetNumAuctionItems, _G.GetAuctionItemInfo = nil, nil, nil
end

---------------------------------------------------------------- F189 My Auctions
local function store() -- the last scan: lowest 80 for item 7 (others: 5 at 80, 2 at 90, mine 1 at 100), item 8 mine alone at 50
    return { items = { [7] = { min = 80 }, [8] = { min = 50 }, [9] = { min = 30 } }, dist = { [7] = { 80, 5, 90, 2, 100, 1 }, [8] = { 50, 1 }, [9] = { 30, 4 } } }
end
local OWNED = {
    { auctionID = 1, itemKey = { itemID = 7 }, quantity = 1, buyoutAmount = 100, timeLeftSeconds = 3600, status = 0 },
    { auctionID = 2, itemKey = { itemID = 8 }, quantity = 1, buyoutAmount = 50, timeLeftSeconds = 7200, status = 0 },
    { auctionID = 3, itemKey = { itemID = 9 }, quantity = 2, buyoutAmount = 60, timeLeftSeconds = 60, status = 0 },
    { auctionID = 4, itemKey = { itemID = 7 }, quantity = 1, buyoutAmount = 100, status = 1 },
}
function T.test_my_auctions_status_ahead_and_counters()
    local A = load().AuctionTools
    local rows, n = A.MyAuctions(OWNED, store(), { sold7 = 6 })
    eq(#rows, 4)
    local by = {}
    for _, r in ipairs(rows) do by[r.ref] = r end
    eq(by[1].status, "undercut"); eq(by[1].pct, 20, "80 is 20% under 100"); eq(by[1].ahead, 7, "5 at 80 and 2 at 90"); eq(by[1].lowest, 80); eq(by[1].left, 3600)
    eq(by[2].status, "lowest", "only mine at 50")
    eq(by[3].status, "matched", "30 each, others list at 30 too"); eq(by[3].unit, 30); eq(by[3].ahead, 0)
    eq(by[4].status, "sold")
    eq(n.auctions, 3); eq(n.undercut, 1); eq(n.listed, 100 + 50 + 60); eq(n.sold7, 6)
    eq(rows[1].status, "undercut", "undercut first")
    eq(#A.FilterAuctions(rows, "undercut"), 1); eq(#A.FilterAuctions(rows, "sold"), 1); eq(#A.FilterAuctions(rows, "all"), 4)
end

function T.test_cancel_undercut_label_counts_and_cancels_one_per_click()
    local ns = load()
    local A = ns.AuctionTools
    ns.AH.Save({ [7] = { min = 80, median = 90, qty = 8 }, [8] = { min = 50, median = 50, qty = 1 } }, NOW, "Alliance")
    local cancelled = {}
    _G.C_AuctionHouse = { GetOwnedAuctions = function() return OWNED end, CancelAuction = function(ref) cancelled[#cancelled + 1] = ref end }
    eq(A.CancelUndercutText(), "Cancel Undercut (1)")
    quiet(function() A.CancelNext(nil) end)
    eq(#cancelled, 1, "one cancel per click"); eq(cancelled[1], 1)
    _G.C_AuctionHouse = nil
end

-- review r1: the scan holds your own listings; your cheaper auction is not an undercut of your dearer one (cancelling it loses the deposit)
function T.test_own_cheaper_auction_is_not_an_undercut()
    local ns = load()
    local A = ns.AuctionTools
    local own = { { auctionID = 1, itemKey = { itemID = 7 }, quantity = 1, buyoutAmount = 100, status = 0 },
        { auctionID = 2, itemKey = { itemID = 7 }, quantity = 2, buyoutAmount = 160, status = 0 } } -- 80 each
    local st = { items = { [7] = { min = 80 } }, dist = { [7] = { 80, 2, 100, 1 } } } -- only mine
    local rows, n = A.MyAuctions(own, st)
    eq(n.undercut, 0, "nobody else lists it")
    for _, r in ipairs(rows) do assert(r.status == "lowest", r.ref .. " " .. r.status) end
    ns.AH.Save({ [7] = { min = 80, median = 90, qty = 3 } }, NOW, "Alliance")
    ns.AH.Latest("Alliance").dist = { [7] = { 80, 2, 100, 1 } }
    local cancelled = 0
    _G.C_AuctionHouse = { GetOwnedAuctions = function() return own end, CancelAuction = function() cancelled = cancelled + 1 end }
    eq(A.CancelUndercutText(), "Cancel Undercut (0)")
    quiet(function() A.CancelNext(nil) end)
    eq(cancelled, 0, "never cancels on your own price")
    st.dist[7] = { 70, 3, 80, 2, 100, 1 } -- someone else at 70: both undercut
    eq(select(2, A.MyAuctions(own, st)).undercut, 2)
    _G.C_AuctionHouse = nil
end

---------------------------------------------------------------- F187 sell queue "Up Next"
function T.test_durations_are_2_8_24_hours_on_forever()
    local S = load().Sell
    eq(S.DUR_HOURS[1], 2); eq(S.DUR_HOURS[2], 8); eq(S.DUR_HOURS[3], 24)
end

function T.test_skip_moves_up_next_and_you_get_after_the_cut()
    local S = load().Sell
    local function row(id, price) return S.Row({ id = id, qty = 4 }, { price = price, avg = price, lowest = price + 1 }, { depUnit = 2 }) end
    local rows = { row(1, 1000), row(2, 500) }
    eq(S.Next(rows).id, 1)
    S.Skip(rows[1])
    eq(S.Next(rows).id, 2, "skipped: the next one is up"); eq(S.Left(rows), 1)
    eq(S.YouGet(rows[2]), 2000 - 100, "4 x 500 less the 5% cut (the deposit comes back on a sale)")
    local t = S.UpNextText(rows[2], function(c) return c .. "c" end)
    assert(t:find("4 @ 500c", 1, true) and t:find("you get 1900c after the cut", 1, true), t)
end

function T.test_last_post_is_remembered_per_item()
    local ns = load()
    local keep = { _G.Enum, _G.ItemLocation, _G.C_Container, _G.C_Item } -- later suites read these globals
    _G.Enum = { ItemCommodityStatus = { Commodity = 2 } }
    _G.ItemLocation = { CreateFromBagAndSlot = function(_, b, s) return { b = b, s = s } end }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end, GetContainerItemInfo = function() return { itemID = 2589, stackCount = 20 } end }
    _G.C_Item = { GetItemCount = function() return 20 end, GetItemInfo = function() end }
    _G.C_AuctionHouse = { PostItem = function() end, GetItemCommodityStatus = function() return 2 end, PostCommodity = function() end }
    quiet(function() ns.AuctionTools.SellAll(2589, { price = 77, qty = 6, dur = 3 }) end)
    local p = ns.Sell.LastPost(2589)
    eq(p.price, 77); eq(p.qty, 6); eq(p.dur, 3); eq(p.at, NOW)
    eq(ns.Sell.LastPost(1), nil)
    local t = ns.Sell.UpNextText({ id = 2589, qty = 6, price = 80, gross = 480, cutC = 24 }, function(c) return c .. "c" end)
    assert(t:find("last 77c", 1, true), t)
    _G.C_AuctionHouse = nil
    _G.Enum, _G.ItemLocation, _G.C_Container, _G.C_Item = keep[1], keep[2], keep[3], keep[4]
end

---------------------------------------------------------------- F188 the ladder with "Your price"
function T.test_ladder_puts_your_price_in_place_and_says_where_you_stand()
    local S = load().Sell
    local tiers = { { unit = 80, qty = 5 }, { unit = 90, qty = 2 }, { unit = 120, qty = 10 } }
    local rows, x = S.YourLadder(tiers, 90, 4)
    eq(#rows, 4); eq(rows[3].yours, true, "after the equal tier"); eq(rows[3].unit, 90); eq(rows[3].qty, 4)
    eq(x.total, 17); eq(x.below, 5)
    eq(x.note, "5 listed under your price")
    _, x = S.YourLadder(tiers, 80, 1); eq(x.note, "Matches the cheapest")
    rows, x = S.YourLadder(tiers, 70, 1); eq(rows[1].yours, true); assert(x.note:find("^Cheapest by "), x.note)
    _, x = S.YourLadder({}, 70, 1); eq(x.note, "Nobody else lists it"); eq(x.total, 0)
    -- own listings in the ladder do not count as others
    _, x = S.YourLadder({ { unit = 60, qty = 1, mine = true }, { unit = 80, qty = 2 } }, 80, 1); eq(x.note, "Matches the cheapest"); eq(x.total, 2)
end

---------------------------------------------------------------- F200 watch list
function T.test_watch_tells_once_per_price_and_rearms()
    local A = load().AuctionTools
    local w = {}
    eq(A.WatchSet(w, 7, 100), true)
    local said = A.WatchCheck(w, { [7] = 120 }); eq(#said, 0, "over target")
    said = A.WatchCheck(w, { [7] = 95 }); eq(#said, 1); eq(said[1].id, 7); eq(said[1].price, 95)
    eq(#A.WatchCheck(w, { [7] = 95 }), 0, "same price: once")
    eq(#A.WatchCheck(w, { [7] = 90 }), 1, "lower: again")
    eq(#A.WatchCheck(w, { [7] = 150 }), 0)
    eq(#A.WatchCheck(w, { [7] = 90 }), 1, "back under after rising: again")
    eq(A.WatchUnder(w, { [7] = 90 }), 1)
end

function T.test_watch_cap_100()
    local A = load().AuctionTools
    local w = {}
    for i = 1, 100 do assert(A.WatchSet(w, i, 10)) end
    eq(A.WatchSet(w, 101, 10), false, "the 101st is refused")
    eq(A.WatchSet(w, 5, 20), true, "an existing one can change"); eq(w[5].p, 20)
    A.WatchSet(w, 5, nil); eq(w[5], nil, "nil stops watching")
end

return T
