-- Browse.lua with a fake C_AuctionHouse: browse to results (query, our columns, sort), the item view for items and commodities,
-- a commodity ladder click sets the quantity and total, the buy aborts when the total rises, searches wait for the throttle.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ENUM = { AuctionHouseFilter = { UsableOnly = 0, PoorQuality = 1, CommonQuality = 2, UncommonQuality = 3, RareQuality = 4, EpicQuality = 5, LegendaryQuality = 6 },
    AuctionHouseSortOrder = { Price = 0, Name = 1 } }
-- a fake AH: ready flag, a log of sent messages, canned results
local function fakeAH()
    local A = { ready = true, sent = {}, log = {} }
    _G.C_AuctionHouse = {
        IsThrottledMessageSystemReady = function() return A.ready end,
        SendBrowseQuery = function(q) A.sent[#A.sent + 1] = q end,
        GetBrowseResults = function() return {
            { itemKey = { itemID = 2589, itemLevel = 5 }, totalQuantity = 700, minPrice = 80 },
            { itemKey = { itemID = 2312, itemLevel = 18 }, totalQuantity = 3, minPrice = 675 } } end,
        GetItemKeyInfo = function(k) return ({ [2589] = { itemName = "Linen Cloth", quality = 1, isCommodity = true }, [2312] = { itemName = "Fine Leather Gloves", quality = 2, isCommodity = false } })[k.itemID] end,
        SendSearchQuery = function(k) A.sent[#A.sent + 1] = { search = k.itemID } end,
        GetNumCommoditySearchResults = function() return 3 end,
        GetCommoditySearchResultInfo = function(_, i) return ({ { unitPrice = 192, quantity = 205 }, { unitPrice = 194, quantity = 100 }, { unitPrice = 196, quantity = 179 } })[i] end,
        GetNumItemSearchResults = function() return 2 end,
        GetItemSearchResultInfo = function(_, i) return ({ { auctionID = 11, buyoutAmount = 675, bidAmount = 500, minBid = 500, timeLeft = 2, itemKey = { itemLevel = 18 }, quantity = 1 },
            { auctionID = 12, buyoutAmount = 900, minBid = 600, timeLeft = 3, quantity = 1 } })[i] end,
        PlaceBid = function(a, c) A.log[#A.log + 1] = "bid " .. a .. " " .. c end,
        MakeItemKey = function(id) return { itemID = id } end,
        StartCommoditiesPurchase = function(id, q) A.log[#A.log + 1] = "start " .. id .. " " .. q end,
        ConfirmCommoditiesPurchase = function(id, q) A.log[#A.log + 1] = "confirm " .. id .. " " .. q end,
        CancelCommoditiesPurchase = function() A.log[#A.log + 1] = "cancel" end,
    }
    _G.Enum = ENUM
    return A
end
local function load()
    Mock.reset()
    local A = fakeAH()
    _G.TorporSimCharDB = {}
    local ns = Mock.load("Json", "Settings", "AH", "Market", "Shop", "Tools", "Browse", "PriceString", "SearchString")
    ns.AH.open = true
    ns.Market.TSM = function(id) return id == 2589 and { market = 100 } or nil end
    ns.Wanted = function(id) return id == 2312 and { ep = 12.4 } or nil end
    return ns, A
end
local function done() _G.C_AuctionHouse, _G.Enum = nil, nil end

function T.test_no_results_says_what_to_try()
    local ns, A = load()
    local B = ns.Browse
    B.V.catFilters = nil
    _G.C_AuctionHouse.GetBrowseResults = function() return {} end
    B.Search({ text = "nothing like this" })
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    done()
    eq(B.V.status, "No results: try fewer words, or clear the level/quality filters")
end

function T.test_browse_to_results()
    local ns, A = load()
    local B = ns.Browse
    B.V.catFilters = nil
    B.Search({ text = "cloth", minLevel = 5, usable = true, quality = 2, filters = { { classID = 7 } } })
    local q = A.sent[1]
    eq(q.searchString, "cloth"); eq(q.minLevel, 5); eq(q.itemClassFilters[1].classID, 7)
    eq(q.filters[1], ENUM.AuctionHouseFilter.UsableOnly); eq(#q.filters, 1 + 4, "usable + Uncommon..Legendary")
    eq(B.DB().recent[1], "cloth", "recent search kept")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    local rows = B.V.rows
    eq(#rows, 2); eq(rows[1].name, "Linen Cloth", "lowest first"); eq(rows[1].tsm, 100); eq(rows[1].pct, -20, "20% under TSM market")
    eq(rows[2].ep, 12.4, "EP badge from the plan")
    B.Sort(rows, "avail", true); eq(rows[1].id, 2589)
    B.Sort(rows, "ep", true); eq(rows[1].id, 2312, "EP first"); B.Sort(rows, "name", false); eq(rows[1].name, "Fine Leather Gloves")
    eq(B.ToggleFav(2312), true); eq(B.DB().fav[2312], true)
    -- owner 2026-12-09: square category tiles, no WoW Token; a breadcrumb back up
    local cats = { { name = "WoW Token" }, { name = "Armor", subCategories = { { name = "Plate", subCategories = { { name = "Head" } } } } }, { name = "Trade Goods" }, { name = "Battle Pets" } }
    local top = B.Tiles(cats, {})
    eq(#top, 2, "only what Forever uses"); eq(top[1].name, "Armor"); assert(top[1].icon and top[1].kids)
    local sub, crumbs = B.Tiles(cats, top[1].path)
    eq(sub[1].name, "Plate"); eq(crumbs[1], "Armor"); eq(sub[1].icon, top[1].icon, "sub tiles keep the top icon")
    local _, c2 = B.Tiles(cats, sub[1].path); eq(table.concat(c2, " > "), "Armor > Plate")
    -- owner: each subcategory its own icon; siblings never share one unless a category has none of its own
    local function kids(names) local t = {} for i, n in ipairs(names) do t[i] = { name = n, subCategories = n == "Mail" and { { name = "Head" }, { name = "Chest" }, { name = "Hands" } } or nil } end return t end
    local cats2 = {
        { name = "Trade Goods", subCategories = kids({ "Parts", "Cloth", "Leather", "Metal & Stone", "Cooking", "Herb", "Enchanting", "Elemental", "Other" }) },
        { name = "Weapons", subCategories = kids({ "One-Handed Axes", "Two-Handed Axes", "Bows", "Guns", "One-Handed Maces", "Two-Handed Maces", "Polearms",
            "One-Handed Swords", "Two-Handed Swords", "Staves", "Fist Weapons", "Daggers", "Thrown", "Crossbows", "Wands", "Fishing Poles" }) },
        { name = "Armor", subCategories = kids({ "Plate", "Mail", "Leather", "Cloth", "Shields", "Miscellaneous" }) },
    }
    local function distinct(tiles, what)
        local seen = {}
        for _, t in ipairs(tiles) do
            if B.SubIcon(t.crumbs, t.name) then assert(not seen[t.icon], what .. ": " .. t.name .. " shares " .. tostring(t.icon) .. " with " .. tostring(seen[t.icon])); seen[t.icon] = t.name end
        end
        return seen
    end
    for _, top in ipairs(B.Tiles(cats2, {})) do
        local list, crumbs = B.Tiles(cats2, top.path)
        for _, t in ipairs(list) do t.crumbs = crumbs end
        distinct(list, top.name)
        for _, t in ipairs(list) do
            if t.kids then local l2, c2 = B.Tiles(cats2, t.path); for _, x in ipairs(l2) do x.crumbs = c2 end; distinct(l2, t.name); assert(l2[1].icon ~= t.icon, "slot icons under Mail") end
        end
    end
    local tg = B.Tiles(cats2, { 1 })
    assert(tg[3].icon ~= B.Tiles(cats2, { 3 })[3].icon, "Trade Goods > Leather is not the leather chest")
    local lr = B.LadderRows({ { unit = 192, qty = 205 }, { unit = 196, qty = 179 } })
    eq(lr[2].upTo, 384); eq(lr[2].total, 205 * 192 + 179 * 196, "running total per row")
    local lo = B.DetailLayout(700, 600); eq(lo.mode, "two", "both auction houses side by side"); assert(lo.chartH >= 90)
    eq(B.DetailLayout(300, 300).mode, "one")
    done()
end

function T.test_item_view_both_kinds_and_buyout()
    local ns, A = load()
    local B = ns.Browse
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    local gloves, cloth
    for _, r in ipairs(B.V.rows) do if r.id == 2312 then gloves = r else cloth = r end end
    B.Open(gloves); eq(B.V.item.commodity, false)
    B.OnEvent("ITEM_SEARCH_RESULTS_UPDATED")
    eq(#B.V.listings, 2); eq(B.V.listings[1].buyout, 675); eq(B.V.listings[1].level, 18)
    B.V.pick = 1; B.Buy(); eq(A.log[1], "bid 11 675", "one click, the buyout")
    B.V.pick = 2; B.Bid(); eq(A.log[2], "bid 12 600", "minimum bid")
    B.Open(cloth); eq(B.V.item.commodity, true)
    B.OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
    eq(#B.V.tiers, 3)
    done()
end

-- owner 2026-12-09: picking the 1s 96c row bought the 205 at 1s 92c first; the row now sets "up to here"
function T.test_commodity_row_sets_qty_and_guard()
    local ns, A = load()
    local B = ns.Browse
    local tiers = { { unit = 192, qty = 205 }, { unit = 194, qty = 100 }, { unit = 196, qty = 179 } }
    eq(B.UpTo(tiers, 3), 484, "everything up to and including the row")
    local l = B.Ladder(tiers, 484)
    eq(l.qty, 484); eq(l.total, 205 * 192 + 100 * 194 + 179 * 196); eq(l.top, 196)
    eq(B.Ladder(tiers, 1000).qty, 484, "only what is listed")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    for _, r in ipairs(B.V.rows) do if r.id == 2589 then B.Open(r) end end
    B.OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 2589)
    B.V.qty = B.UpTo(B.V.tiers, 2)
    B.Buy(); eq(A.log[1], "start 2589 305")
    B.OnEvent("COMMODITY_PRICE_UPDATED", 193, 205 * 192 + 100 * 194 + 1) -- total rose by 1c
    eq(A.log[2], "cancel", "aborted above the shown total")
    B.Buy(); B.OnEvent("COMMODITY_PRICE_UPDATED", 193, 205 * 192 + 100 * 194)
    B.Buy(); eq(A.log[#A.log], "confirm 2589 305", "second click confirms at the shown total")
    done()
end

function T.test_throttle_queue()
    local ns, A = load()
    local B = ns.Browse
    A.ready = false
    B.Search({ text = "a" }); B.Search({ text = "b" })
    eq(#A.sent, 0, "waits for the AH"); assert(B.queue.waiting, "shows waiting")
    A.ready = true
    B.OnEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eq(#A.sent, 1, "only the newest search"); eq(A.sent[1].searchString, "b"); eq(B.queue.waiting, nil)
    done()
end

-- F375: the search box takes search strings; ';' runs one after another through the throttle and the results merge
function T.test_search_string_multi_merge()
    local ns, A = load()
    local B = ns.Browse
    eq(B.Run("cloth; =fine leather gloves"), true)
    eq(#A.sent, 1, "one at a time"); eq(A.sent[1].searchString, "cloth")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    eq(#A.sent, 2, "the next after the first's results"); eq(A.sent[2].searchString, "fine leather gloves")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    eq(#A.sent, 2, "done"); eq(#B.V.rows, 2, "merged, each item once")
    eq(B.DB().recent[1], "cloth; =fine leather gloves", "the whole string is a recent search")
    done()
end
function T.test_search_string_blocks_and_post_filters()
    local ns, A = load()
    local B = ns.Browse
    local ok, e = B.Run("cloth/xyz")
    eq(ok, false); eq(#A.sent, 0, "an unknown part never runs"); assert(e:find("unknown filter: xyz"), e); assert(B.V.err)
    B.Run("/max 1s/qty 20")
    eq(B.V.err, nil)
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    eq(#B.V.rows, 1, "above max hidden"); eq(B.V.rows[1].id, 2589)
    B.Open(B.V.rows[1]); eq(B.V.qty, 20, "qty sets the buy quantity")
    done()
end
function T.test_search_string_offline()
    local ns = load()
    local B = ns.Browse
    ns.AH.open = false
    ns.AH.Latest = function() return { at = 1, items = { [2589] = { min = 80, qty = 5 }, [2312] = { min = 675, qty = 1 } } } end
    ns.Market.Info = function(id) return ({ [2589] = "Linen Cloth", [2312] = "Fine Leather Gloves" })[id], nil, 1 end
    B.Run("linen; gloves/max 5s")
    eq(#B.V.rows, 1, "gloves at 6s 75c are above 5s"); eq(B.V.rows[1].id, 2589)
    B.Run("linen; gloves/max 7s")
    eq(#B.V.rows, 2, "both searches merged offline")
    done()
end
function T.test_variants_open_and_cycle()
    local ns, A = load()
    local B = ns.Browse
    _G.C_AuctionHouse.GetBrowseResults = function() return {
        { itemKey = { itemID = 2312, itemLevel = 18 }, totalQuantity = 1, minPrice = 900 },
        { itemKey = { itemID = 2312, itemLevel = 20, itemSuffix = 7 }, totalQuantity = 2, minPrice = 700 } } end
    B.Run("gloves")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    eq(#B.V.rows, 1, "one row per item"); local r = B.V.rows[1]
    eq(#r.variants, 2); eq(r.min, 700); eq(r.avail, 3)
    B.Open(r); eq(A.sent[#A.sent].search, 2312)
    B.NextVariant(); eq(B.V.vk, 2, "the second variant"); eq(#A.sent, 3, "its own listings")
    done()
end
function T.test_run_saved_search_all()
    local ns, A = load()
    local B, SS = ns.Browse, ns.SearchString
    SS.Save("a", "cloth"); SS.Save("b", "gloves;bag")
    B.RunSaved()
    for _ = 1, 3 do B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end
    eq(#A.sent, 3, "every search of every saved line"); eq(A.sent[3].searchString, "bag")
    B.RunSaved({ [1] = true }); eq(A.sent[4].searchString, "cloth", "only the ticked")
    done()
end

function T.test_save_box_edit_keeps_place()
    local ns = load()
    local B, SS = ns.Browse, ns.SearchString
    B.SaveBox("cloth"); B.SaveBox("bag")
    eq(SS.Saved()[1].name, "cloth"); eq(B.V.left, "saved", "the Saved pane shows")
    B.V.editing = 1; B.SaveBox("wool/common")
    eq(SS.Saved()[1].name, "cloth", "keeps its name"); eq(SS.Saved()[1].text, "wool/common"); eq(#SS.Saved(), 2)
    local i, e = B.SaveBox("x/max 5q"); eq(i, nil); assert(B.V.err == e and e)
    done()
end

-- review r1: a later page (BROWSE_RESULTS_ADDED) of the finished search keeps its post-filters and the merged list
function T.test_added_page_keeps_post_filters()
    local ns = load()
    local B = ns.Browse
    B.Run("/max 1s")
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    eq(#B.V.rows, 1)
    B.OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    eq(#B.V.rows, 1, "max 1s still hides the gloves")
    done()
end
-- review r1: editing a saved row is bounded like Save (SavedVariables stay bounded)
function T.test_save_box_edit_is_bounded()
    local ns = load()
    local B, SS = ns.Browse, ns.SearchString
    B.SaveBox("cloth")
    B.V.editing = 1
    local i = B.SaveBox(string.rep("a", 400))
    eq(i, nil, "too long"); eq(SS.Saved()[1].text, "cloth")
    done()
end

-- F095: John's read tool: the best cheap upgrades on the AH right now (item, slot, price, EP per gold), never gold or other characters
function T.test_cheap_top_and_john_tool()
    local ns = load()
    local B = ns.Browse
    local rows = { { id = 1, slot = 1, price = 500, per = 2, g = 9, lowest = 500, listed = 3, name = "secret" }, { id = 2, slot = 2, price = 100, per = 7, g = 4, lowest = 100, listed = 1 },
        { id = 3, slot = 3, price = 900, per = 1, g = 3, lowest = 900, listed = 1 } }
    local top = B.CheapTop(rows, 2)
    eq(#top, 2, "capped"); eq(top[1].i, 2, "best EP per gold first"); eq(top[2].i, 1)
    eq(top[1].s, "Neck"); eq(top[1].p, 100)
    eq(top[1].name, nil, "only the documented fields")
    eq(#B.CheapTop(nil, 5), 0)
    -- registration on login, as a read tool, once
    local TL = ns.Tools
    assert(TL, "Tools loaded")
    B.OnEvent("PLAYER_LOGIN"); B.OnEvent("PLAYER_LOGIN")
    local found
    for _, t in ipairs(TL.List()) do if t.name == "browse.cheap_upgrades" then found = t end end
    assert(found and found.kind == "read", "browse.cheap_upgrades is a read tool")
    local r = TL.Call("browse.cheap_upgrades", { count = 3 })
    assert(r.ok, tostring(r.err))
    assert(type(r.r) == "table")
    done()
end

-- review F095 #1/#2: John caps a tool result at T.RESULT_MAX bytes of JSON: the default answer must fit, and carry the scan's age
function T.test_cheap_top_default_fits_the_result_cap_and_has_age()
    local ns = load()
    local B, TL = ns.Browse, ns.Tools
    local rows = {}
    for i = 1, 6 do rows[i] = { id = 12000 + i * 111, slot = 16, price = 12345678 + i, per = 12.3456789 - i, listed = 120 } end
    local now = os.time()
    local top = B.CheapTop(rows, nil, { at = now - 3 * 3600 })
    eq(#top, 2, "default count is 2")
    local j = ns.Json.encode(top)
    assert(#j <= TL.RESULT_MAX, "encoded " .. #j .. " bytes > " .. TL.RESULT_MAX .. ": " .. j)
    eq(top[1].e, 11.3, "per rounded to 1 decimal")
    eq(top[1].a, 3, "scan age in hours")
    eq(B.CheapTop(rows, 1, nil)[1].a, nil, "no scan, no age")
end

return T
