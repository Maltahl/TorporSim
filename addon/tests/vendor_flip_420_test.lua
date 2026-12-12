-- in game 2026-12-11 (Market > Vendor flips, Raw Plated Armorfish, vendor 70c): the list said "Lowest 66c, buy and vendor for +20c"
-- while the live ladder opened 8 minutes after the scan started at 97c (the 66c ones were gone); John said "Good buy: 12% under the
-- usual 75c" at 97c, and Suggested posted at 80c (the 7-day average) under a 97c lowest. A live ladder is the current price: it
-- replaces the scan's lowest and ladder for that item, and John and the post rule read it.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local NOW = 100 * DAY
local FISH = 13888
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local LIVE = { { 97, 12 }, { 98, 72 }, { 99, 2803 } }
local function setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = { itemCache = { [FISH] = "1\t133888\t1\tRaw Plated Armorfish" } }, {}
    _G.time = function() return NOW end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) if id == FISH then return "Raw Plated Armorfish", nil, 1, 1, 1, nil, nil, 20, nil, 133888, 70 end end
    _G.C_AuctionHouse = nil
    local ns = Mock.load("Json", "Panels", "AH", "Market", "PriceRule", "Shop", "Browse")
    local A = ns.AH
    -- the last full scan, 8 minutes old: 5 at 66c (under vendor), then the 97c+ ladder; history averages 80c over the week
    A.Save({ [FISH] = { min = 66, median = 99, qty = 5472, mv = 99, n = 167 } }, NOW - 8 * 60, "Alliance",
        { [FISH] = { 66, 5, 97, 12, 98, 72, 99, 2803 } })
    local st = A.Latest("Alliance")
    st.full = true
    st.hist[FISH] = { { NOW - 5 * DAY, 70, 75, 5000, 75 }, { NOW - 3 * DAY, 70, 80, 5000, 80 }, { NOW - 8 * 60, 66, 99, 5472, 85 } }
    return ns
end
-- the AH open with the live commodity search answering LIVE
local function openLive(ns)
    local A = ns.AH
    A.open, A.openKey = true, "Alliance"
    _G.C_AuctionHouse = {
        GetNumCommoditySearchResults = function(id) return id == FISH and #LIVE or 0 end,
        GetCommoditySearchResultInfo = function(id, i) local r = LIVE[i]; return r and { unitPrice = r[1], quantity = r[2], numOwnerItems = 0 } end,
    }
end

-- bug 1: the flip list comes from current listings; a live ladder over vendor drops the flip
function T.test_live_ladder_over_vendor_drops_the_flip()
    local ns = setup()
    local R, B, A = ns.PriceRule, ns.Browse, ns.AH
    local flips = R.Flips(A.Latest("Alliance"))
    eq(#flips, 1, "the scan alone: one flip"); eq(flips[1].profit, 20, "5 x (70 - 66)")
    openLive(ns)
    B.ReadCommodity(FISH)
    eq(A.Latest("Alliance").items[FISH].min, 97, "the scan's lowest is the live one now")
    eq(#R.Flips(A.Latest("Alliance")), 0, "97c is over the 70c vendor price: no flip")
    A.open = nil
    local list = B.VendorFlips()
    eq(#list, 0, "gone from Vendor flips"); eq(#B.V.rows, 0)
end

-- the green chip shows the ladder's profit (each tier at its own price), not the lowest price times every unit under vendor
function T.test_flip_chip_counts_each_tier_at_its_price()
    local ns = setup()
    local R, A, B = ns.PriceRule, ns.AH, ns.Browse
    local st = A.Latest("Alliance")
    st.dist[FISH] = { 66, 5, 68, 10, 97, 12 }
    local flips = R.Flips(st)
    eq(flips[1].n, 15); eq(flips[1].profit, 5 * 4 + 10 * 2)
    eq(plain(R.FlipChip(70, 66, 15, flips[1].profit)), "Below vendor: buy and vendor for +40c")
    eq(R.FlipChip(70, 97, 1, 40), nil, "no flip at a lowest over vendor, whatever the total")
    B.VendorFlips()
    eq(B.V.rows[1].flip, 40)
end

-- a browse scan has one bucket per item (its lowest price x every unit listed): only one unit is known at that price
function T.test_browse_scan_flip_counts_one_unit()
    local ns = setup()
    local R, A = ns.PriceRule, ns.AH
    local st = A.Latest("Alliance")
    st.full, st.dist[FISH] = nil, { 66, 5472 }
    local flips = R.Flips(st)
    eq(flips[1].n, 1); eq(flips[1].profit, 4)
end

-- bug 2: John judges the price you would pay (the ladder), never an older scan lowest
function T.test_john_judges_the_live_ladder()
    local ns = setup()
    local R = ns.PriceRule
    local tiers = {}; for i, t in ipairs(LIVE) do tiers[i] = { unit = t[1], qty = t[2] } end
    local a = R.Advice({ lowest = 66, avg14 = 75, n = 10, tiers = tiers, qty = 1 })
    assert(a.verdict ~= "buy", "97c over a usual 75c is no good buy: " .. plain(a.reason))
    assert(not plain(a.reason):find("under the usual", 1, true), a.reason)
    eq(a.verdict, "wait"); assert(plain(a.reason):find("29% over the usual 75c", 1, true), a.reason)
    local b = R.BuyAdvice(FISH, "Alliance", 1, tiers)
    eq(b.verdict, "wait", "BuyAdvice with the live ladder: " .. plain(b.reason))
    -- a real good buy still says so
    local g = R.Advice({ lowest = 60, avg14 = 75, n = 10, tiers = { { unit = 60, qty = 5 } }, qty = 1 })
    eq(g.verdict, "buy"); assert(plain(g.reason):find("Good buy: 20% under the usual 75c", 1, true), g.reason)
end

-- bug 3: in a rising market the post rule rides the current lowest, it does not post at the week's average under it
function T.test_suggested_post_follows_the_live_lowest()
    local ns = setup()
    local R, B = ns.PriceRule, ns.Browse
    openLive(ns)
    B.ReadCommodity(FISH)
    local p, s = R.Suggest(FISH, "Alliance")
    eq(s.lowest, 97); eq(p, 96, "lowest 97c - 1c, not the 80c average"); eq(s.why, "lowest")
    assert(plain(R.Reason(s)):find("lowest 97c -> posting at 96c", 1, true), R.Reason(s))
end

-- an empty live answer leaves the scan alone (the search may just not have filled yet)
function T.test_empty_live_answer_keeps_the_scan()
    local ns = setup()
    local B, A = ns.Browse, ns.AH
    openLive(ns)
    LIVE, _G.C_AuctionHouse.GetNumCommoditySearchResults = LIVE, function() return 0 end
    B.ReadCommodity(FISH)
    eq(A.Latest("Alliance").items[FISH].min, 66)
end

-- review r1: the flips list reads the open AH's scan (the one the live ladder updates), not the newest of the two
function T.test_flips_read_the_open_ah_when_it_is_open()
    local ns = setup()
    local B, A = ns.Browse, ns.AH
    -- a newer Blackwater scan with its own flip of the fish; the player stands at the Alliance AH
    A.Save({ [FISH] = { min = 60, median = 99, qty = 9, mv = 99 } }, NOW - 60, "Neutral", { [FISH] = { 60, 9 } })
    A.Latest("Neutral").full = true
    openLive(ns)
    B.ReadCommodity(FISH)
    local list = B.VendorFlips()
    eq(#list, 0, "the Alliance AH is open: its live 97c, not Blackwater's 60c")
    A.open = nil
    eq(#B.VendorFlips(), 1, "closed: the newest scan (Blackwater)")
end

-- review r1: sold out (a full, empty answer) ends the flip; a not-yet-full empty answer changes nothing
function T.test_sold_out_ends_the_flip()
    local ns = setup()
    local B, A, R = ns.Browse, ns.AH, ns.PriceRule
    openLive(ns)
    local full = false
    _G.C_AuctionHouse.GetNumCommoditySearchResults = function() return 0 end
    _G.C_AuctionHouse.HasFullCommoditySearchResults = function() return full end
    B.ReadCommodity(FISH)
    eq(#R.Flips(A.Latest("Alliance")), 1, "not full yet: kept")
    full = true
    B.ReadCommodity(FISH)
    eq(#R.Flips(A.Latest("Alliance")), 0, "nothing listed now: no flip")
    -- review r2: the detail pane shows no lowest (and so no flip chip) from the scan's own history point
    local m = ns.Market.Model(FISH, { scan = A.Latest("Alliance"), vendor = 70, now = NOW })
    eq(m.min, nil, "detail: no lowest"); eq(R.FlipChip(70, m.min, 1), nil)
end

-- review r1: a plain item's listings are its live ladder (buyout per unit); Back rebuilds Vendor flips
function T.test_item_listings_and_back()
    local ns = setup()
    local B, A, R = ns.Browse, ns.AH, ns.PriceRule
    local GLOVES = 7356
    _G.GetItemInfo = function(id) if id == GLOVES then return "Archer's Gloves", nil, 2, 20, 15, nil, nil, 1, nil, 1, 1789 end end
    A.Save({ [GLOVES] = { min = 1744, median = 1744, qty = 1, mv = 1744 } }, NOW - 60, "Alliance", { [GLOVES] = { 1744, 1 } })
    A.Latest("Alliance").full = true
    eq(#R.Flips(A.Latest("Alliance")), 1)
    A.open, A.openKey = true, "Alliance"
    local L = { { auctionID = 1, buyoutAmount = 3800, quantity = 2 }, { auctionID = 2, buyoutAmount = 2500, quantity = 1 } }
    _G.C_AuctionHouse = { GetNumItemSearchResults = function() return #L end, GetItemSearchResultInfo = function(_, i) return L[i] end }
    B.V.item = { id = GLOVES }
    B.ReadItems({ itemID = GLOVES, itemLevel = 0, itemSuffix = 0 })
    eq(A.Latest("Alliance").items[GLOVES].min, 1900, "3800 for 2: 1900 each")
    eq(#R.Flips(A.Latest("Alliance")), 0)
    -- a suffix key is a part of the item: the scan stays
    A.Latest("Alliance").items[GLOVES].min = 1744
    B.ReadItems({ itemID = GLOVES, itemLevel = 0, itemSuffix = 5 })
    eq(A.Latest("Alliance").items[GLOVES].min, 1744)
    -- Back: the flips list is built again (a flip ended by its live listings leaves the list)
    A.Latest("Alliance").items[GLOVES].min = 1744
    B.V.item = nil
    eq(#B.VendorFlips(), 1); eq(#B.V.rows, 1)
    B.V.item = { id = GLOVES }
    B.ReadItems({ itemID = GLOVES, itemLevel = 0, itemSuffix = 0 })
    B.Back(); eq(B.V.item, nil); eq(#B.V.rows, 0, "rebuilt: the gloves are gone")
end

return T
