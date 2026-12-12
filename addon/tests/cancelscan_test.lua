-- F381 cancel scan + repost loop (spec tsm-ah-auctioning.md A5): the verdict (pure, one test per rule), the scan, one CancelAuction per
-- click or key press, the mail hint, the "reposting" tag, the verdict in My Auctions, John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load()
    Mock.reset()
    _G.print = function() end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell")
    _G.CreateFrame = cf
    return ns
end
local function op(over)
    local G = load().Groups
    local o = {}
    for k, v in pairs(G.DEFAULTS.auction) do o[k] = v end
    for k, v in pairs(over or {}) do o[k] = v end
    return o
end
local V = { min = 100, normal = 300, max = 500, undercut = 1 }
local function verdict(o, mine, list, ctx, v)
    local A = _G.TorporSim.AuctionTools
    ctx = ctx or {}
    if ctx.commodity == nil then ctx.commodity = true end
    return A.CancelVerdict(o, v or V, list or {}, ctx, mine)
end

---------------------------------------------------------------- A5, one per rule
function T.test_cancel_when_undercut()
    local x = verdict(op(), { unit = 250, ref = 1 }, { { unit = 200, qty = 3, seller = "Eve" }, { unit = 250, qty = 1, mine = true } }, { count = 1 })
    eq(x.act, "cancel"); eq(x.why, "undercut"); assert(x.text and x.text:find("undercut", 1, true), tostring(x.text))
    x = verdict(op({ cancelUndercut = false }), { unit = 250, ref = 1 }, { { unit = 200, qty = 3, seller = "Eve" } }, { count = 1 })
    eq(x.act, "keep", "cancel undercut off")
    x = verdict(op(), { unit = 250, ref = 1 }, { { unit = 200, qty = 3, seller = "Bob" } }, { count = 1, white = { bob = true } })
    eq(x.act, "keep", "a whitelisted seller is no competitor")
end
function T.test_keep_when_at_min()
    local list = { { unit = 90, qty = 1, seller = "Eve" } }
    local x = verdict(op({ belowMin = "skip" }), { unit = 100, ref = 1 }, list, { count = 1 })
    eq(x.act, "keep"); assert(x.text:find("min", 1, true), x.text)
    x = verdict(op({ belowMin = "min" }), { unit = 100, ref = 1 }, list, { count = 1 })
    eq(x.act, "keep", "we would post at min again: nothing to gain"); assert(x.text:find("min", 1, true), x.text)
    x = verdict(op({ belowMin = "min" }), { unit = 180, ref = 1 }, list, { count = 1 })
    eq(x.act, "cancel", "above min and undercut: posting at min is lower")
end
function T.test_repost_higher_threshold()
    local list = { { unit = 400, qty = 1, seller = "Eve" } }
    local mine = { unit = 150, ref = 1 }
    local x = verdict(op(), mine, list, { count = 1, threshold = 200 })
    eq(x.act, "cancel"); eq(x.why, "higher"); eq(x.gain, 249, "399 - 150")
    x = verdict(op(), mine, list, { count = 1, threshold = 300 })
    eq(x.act, "keep", "gain 249 is under the 300 threshold")
    x = verdict(op({ cancelHigher = false }), mine, list, { count = 1, threshold = 200 })
    eq(x.act, "keep", "repost higher off")
    x = verdict(op(), mine, list, { count = 1 })
    eq(x.act, "keep", "no threshold value: never")
    x = verdict(op(), { unit = 150, ref = 1 }, { { unit = 150, qty = 1, mine = true } }, { count = 1, threshold = 100 })
    eq(x.act, "cancel", "only we list it: normal 300 is 150 higher")
    x = verdict(op(), { unit = 150, ref = 1 }, {}, { count = 1, threshold = 100 })
    eq(x.act, "keep", "an empty search is no answer, never 'no competition'")
end
function T.test_keep_posted_last_n()
    local list = { { unit = 200, qty = 1, seller = "Eve" } }
    local x = verdict(op({ keepPosted = 1 }), { unit = 250, ref = 1 }, list, { count = 1 })
    eq(x.act, "keep"); assert(x.text:find("keep", 1, true), x.text)
    x = verdict(op({ keepPosted = 1 }), { unit = 250, ref = 1 }, list, { count = 2 })
    eq(x.act, "cancel", "a second auction of ours may go")
end
function T.test_never_cancel_sold()
    local x = verdict(op(), { unit = 250, ref = 1, status = "sold" }, { { unit = 200, qty = 1, seller = "Eve" } }, { count = 1 })
    eq(x.act, "keep"); eq(x.why, "sold")
end
function T.test_no_operation_keeps()
    local x = verdict(nil, { unit = 250, ref = 1 }, { { unit = 200, qty = 1 } }, { count = 1 })
    eq(x.act, "keep"); eq(x.why, "no operation")
end

---------------------------------------------------------------- the scan and the click
local function fakeAH(ns, items, owned)
    local st = { sent = {}, ready = true, cancelled = {}, can = {} }
    _G.C_AuctionHouse = {
        IsThrottledMessageSystemReady = function() return st.ready end,
        MakeItemKey = function(id) return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
        SendSellSearchQuery = function(key) st.sent[#st.sent + 1] = key.itemID end,
        GetNumCommoditySearchResults = function(id) return #(items[id] and items[id].list or {}) end,
        GetCommoditySearchResultInfo = function(id, i) return items[id].list[i] end,
        GetNumItemSearchResults = function(key) return #(items[key.itemID] and items[key.itemID].list or {}) end,
        GetItemSearchResultInfo = function(key, i) return items[key.itemID].list[i] end,
        SupportsCopperValues = function() return true end,
        GetOwnedAuctions = function() return st.owned end,
        CanCancelAuction = function(ref) return st.can[ref] ~= false end,
        GetCancelCost = function() return 500 end,
        CancelAuction = function(ref) st.cancelled[#st.cancelled + 1] = ref end,
    }
    st.owned = owned
    ns.AH = ns.AH or {}
    ns.AH.open, ns.AH.openKey = true, "Alliance"
    return st
end
local function auc(ref, id, unit, status) return { auctionID = ref, itemKey = { itemID = id }, quantity = 1, buyoutAmount = unit, status = status or 0 } end
local function setup(items, owned)
    local ns = load()
    local G = ns.Groups
    G.Create("Herbs")
    G.SaveOp("auction", "Herbs", { min = "1s", normal = "3s", max = "5s", undercut = "1c", repost = "50c" })
    G.SetOp("Herbs", "auction", "Herbs"); G.Add("Herbs", 2447); G.Add("Herbs", 2770)
    local st = fakeAH(ns, items or {}, owned or {})
    return ns, st
end
function T.test_cancel_scan_one_query_per_owned_item()
    local ns, st = setup({}, { auc(11, 2447, 250), auc(12, 2447, 260), auc(13, 2770, 300), auc(14, 999, 5) })
    local A = ns.AuctionTools
    eq(A.CancelScanStart(), 2, "two items with an operation; 999 has none")
    eq(#st.sent, 1, "one in flight"); eq(st.sent[1], 2447)
    A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    eq(#st.sent, 2); eq(st.sent[2], 2770)
end
function T.test_cancel_next_is_one_cancel_per_click()
    local items = { [2447] = { list = { { unitPrice = 150, quantity = 4, numOwnerItems = 0, owners = { "Eve" } } } },
        [2770] = { list = { { unitPrice = 500, quantity = 1, numOwnerItems = 0, owners = { "Eve" } } } } }
    local ns, st = setup(items, { auc(11, 2447, 250), auc(12, 2447, 260), auc(13, 2770, 300) })
    local A = ns.AuctionTools
    A.CancelScanStart()
    A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
    local rows, n = A.CancelRows()
    eq(n, 3, "two undercut, and 2770 repost higher (399 - 300 = 99 >= 50c)")
    eq(rows[1].verdict.act, "cancel"); eq(rows[1].cost, 500, "the cancel cost is shown")
    eq(A.CancelScanNext(), 12, "top row first: the dearest undercut auction")
    eq(#st.cancelled, 1, "exactly one CancelAuction")
    eq(A.CancelScanNext(), 11); eq(#st.cancelled, 2, "one more per call, never a loop")
    eq(st.cancelled[1], 12); eq(st.cancelled[2], 11)
    st.owned = { auc(13, 2770, 300) } -- AUCTION_CANCELED: the owned list shrinks
    A.OnCancelScanEvent("AUCTION_CANCELED", 11)
    eq(select(2, A.CancelRows()), 1)
end
function T.test_cancel_next_needs_can_cancel_and_no_combat()
    local items = { [2447] = { list = { { unitPrice = 150, quantity = 4, numOwnerItems = 0, owners = { "Eve" } } } } }
    local ns, st = setup(items, { auc(11, 2447, 250) })
    local A = ns.AuctionTools
    A.CancelScanStart(); A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    st.can[11] = false
    eq(A.CancelScanNext(), nil); eq(#st.cancelled, 0, "CanCancelAuction false: no call")
    st.can[11] = true
    _G.InCombatLockdown = function() return true end
    eq(A.CancelScanNext(), nil); eq(#st.cancelled, 0, "never in combat")
    _G.InCombatLockdown = nil
    eq(A.CancelScanNext(), 11)
    eq(A.CancelScanNext(), nil, "the sent auction is not cancelled twice before the list updates"); eq(#st.cancelled, 1)
end
function T.test_cancel_next_binding()
    local ns = setup()
    local f = io.open((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/Bindings.xml")
    local x = f:read("*a"); f:close()
    assert(x:find('name="TORPORSIM_CANCEL_NEXT"', 1, true) and x:find("TorporSim_CancelNext()", 1, true), "the Cancel next binding")
    eq(type(_G.TorporSim_CancelNext), "function"); assert(_G.BINDING_NAME_TORPORSIM_CANCEL_NEXT)
    local n = 0
    ns.AuctionTools.CancelScanNext = function() n = n + 1 end
    _G.TorporSim_CancelNext()
    eq(n, 1, "the key does what the button does")
end

---------------------------------------------------------------- the loop: mail hint, reposting tag, My Auctions
function T.test_cancelled_mail_hint()
    local A = setup().AuctionTools
    local letters = { { kind = "ah_cancelled", read = false }, { kind = "ah_cancelled", read = false }, { kind = "ah_cancelled", read = true },
        { kind = "ah_expired", read = false }, { kind = "ah_sold", read = false } }
    eq(A.CancelledMailCount(letters), 2, "unread cancelled letters only")
    eq(A.CancelledMailText(0), nil)
    assert(A.CancelledMailText(5):find("5", 1, true))
end
function T.test_reposting_tag_within_two_hours()
    local ns = setup()
    local A = ns.AuctionTools
    local t = os.time()
    ns.Ledger = { Me = function() return "Me" end, DB = function() return { cancels = { { id = 2770, t = t - 8000, c = "Me" }, { id = 2447, t = t - 3600, c = "Me" }, { id = 118, t = t - 60, c = "Other" } } } end }
    eq(A.Reposting(2447), true); eq(A.Reposting(2770), false, "older than two hours"); eq(A.Reposting(118), false, "another character's mail")
    local S = ns.Sell
    assert(S.ScanText({ group = "Herbs", reason = "no competition", scan = { count = 1, each = 1 }, reposting = true }):find("reposting", 1, true))
end
function T.test_my_auctions_shows_the_verdict()
    local ns = setup()
    local S = ns.Sell
    local line = S.MineLine({ unit = 250, qty = 1, status = "undercut", lowest = 200, ahead = 3, verdict = { act = "cancel", text = "cancel: undercut", cost = 500 } }, function() return "1 h" end)
    assert(line:find("cancel: undercut", 1, true), line)
    line = S.MineLine({ unit = 250, qty = 1, status = "undercut", lowest = 200, ahead = 3 }, function() return "1 h" end)
    assert(not line:find("cancel", 1, true), "no scan: no verdict")
end

---------------------------------------------------------------- John
function T.test_john_tools()
    local items = { [2447] = { list = { { unitPrice = 150, quantity = 4, numOwnerItems = 0, owners = { "Eve" } } } } }
    local ns, st = setup(items, { auc(11, 2447, 250) })
    local A, TL = ns.AuctionTools, ns.Tools
    A.RegisterTools()
    local r = TL.Call("cancelscan.start", {})
    assert(r.ok, tostring(r.err)); eq(r.r.items, 1)
    A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    r = TL.Call("cancelscan.rows", {})
    eq(r.r[1].id, 2447); eq(r.r[1].act, "cancel")
    for _, row in ipairs(r.r) do for k in pairs(row) do assert(k ~= "unit" and k ~= "price" and k ~= "cost" and k ~= "gold" and k ~= "seller", "no gold amounts: " .. k) end end
    for _, n in ipairs({ "cancelscan.start", "cancelscan.rows", "cancelscan.waiting_back", "cancelscan.cancel_next" }) do assert(TL.reg[n], n .. " is registered") end
    eq(TL.reg["cancelscan.cancel_next"].kind, "prepare", "cancelling is the player's click")
    eq(#st.cancelled, 0, "John cancelled nothing")
    r = TL.Call("cancelscan.cancel_next", {})
    eq(#st.cancelled, 0, "preparing is not cancelling"); assert(type(r.r.label) == "string" or r.ok)
end

---------------------------------------------------------------- safety
function T.test_auction_with_a_bid_is_kept()
    local x = verdict(op(), { unit = 250, ref = 1, bid = true }, { { unit = 200, qty = 1, seller = "Eve" } }, { count = 1 })
    eq(x.act, "keep"); eq(x.text, "has a bid: keep")
    local items = { [2447] = { list = { { unitPrice = 150, quantity = 4, numOwnerItems = 0, owners = { "Eve" } } } } }
    local a = auc(11, 2447, 250); a.bidAmount = 300
    local b = auc(12, 2447, 260); b.bidder = "Eve"
    local ns, st = setup(items, { a, b })
    local A = ns.AuctionTools
    A.CancelScanStart(); A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    eq(A.CancelScanNext(), nil); eq(#st.cancelled, 0, "never cancels an auction with a bid")
end
function T.test_close_drops_the_scan_and_old_lists_expire()
    local items = { [2447] = { list = { { unitPrice = 150, quantity = 4, numOwnerItems = 0, owners = { "Eve" } } } } }
    local ns, st = setup(items, { auc(11, 2447, 250) })
    local A = ns.AuctionTools
    A.CancelScanStart(); A.OnCancelScanEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
    eq(select(2, A.CancelRows()), 1)
    A.cancel.lists[2447].at = os.time() - 1000
    eq(select(2, A.CancelRows()), 0, "a stale search is not trusted")
    A.cancel.lists[2447].at = os.time()
    A.OnCancelScanEvent("AUCTION_HOUSE_CLOSED")
    eq(A.cancel, nil, "closing the house drops the scan")
    eq(A.CancelScanNext(), nil); eq(#st.cancelled, 0)
end
function T.test_cancelled_mail_count_is_per_character()
    local ns = setup()
    local A = ns.AuctionTools
    local me = "Me"
    ns.Ledger = { Me = function() return me end }
    ns.Mailbox = { Letters = function() return { { kind = "ah_cancelled", read = false, money = 0, subject = "s", sender = "x", days = 1 } } end }
    A.ScanMail()
    eq(A.CancelledMailNow(), 1)
    me = "Alt"
    eq(A.CancelledMailNow(), 0, "an alt's count is not shown")
end
function T.test_post_scan_refuses_while_cancel_scan_runs()
    local ns = setup({}, { auc(11, 2447, 250) })
    local A = ns.AuctionTools
    A.CancelScanStart()
    local n, why = ns.Sell.PostScanStart()
    eq(n, nil); assert(why)
    A.OnCancelScanEvent("AUCTION_HOUSE_CLOSED")
    assert(ns.Sell.PostScanStart() ~= nil)
end
return T
