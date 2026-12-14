-- F296 Blizzard AH feed in the addon: TorporSync writes TorporSimPriceMaster.bnet (the parity fixture pricemaster_bnet.lua is the very file
-- torporsync prices.rs makes from aggro-guild's master); PriceHistory.Blizzard reads it per item and house (Alliance, Blackwater; never Horde,
-- never another realm type), and the price lands in crafting (Crafts env.auction after our scans), the shopping list (Shop.Model), the AH
-- view's note and the tooltip, marked "Blizzard". Without feed data nothing shows and nothing breaks.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local NOW = 1797000000

local function setup(feed, realmName)
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.GetRealmName = function() return realmName or "PvP" end
    _G.TorporSimDB = {}
    _G.TorporSimPriceMaster = nil
    if feed then dofile(DIR .. "/fixtures/pricemaster_bnet.lua") end
    local ns = Mock.load("Json", "Export", "Import", "AH", "PriceHistory", "Market", "Tooltip", "Crafts", "PriceString", "Shop")
    ns.GD = { Data = function() return nil end }
    return ns
end

function T.test_parity_fixture_reads_per_item_and_house()
    local ns = setup(true)
    local P = ns.PriceHistory
    local b = P.Blizzard(13446, "Alliance")
    -- "2s,3c,c,3k,4g": min 100, median 120, qty 12, 3-day 128, 14-day 160
    eq(b.min, 100); eq(b.median, 120); eq(b.qty, 12); eq(b.m3, 128); eq(b.m14, 160); eq(b.trend, -20, "3-day against 14-day"); eq(b.at, 1796998000)
    eq(P.Blizzard(13446, "Neutral").median, 128)
    local n = P.Blizzard(13444, "Alliance"); eq(n.m3, nil, "0 = not known"); eq(n.trend, nil)
    eq(P.Blizzard(13446, "Horde"), nil, "no Horde prices")
    eq(P.Blizzard(1, "Alliance"), nil)
    _G.TorporSimPriceMaster.bnet.ah.Alliance[5] = "1,,1,1,1"
    eq(P.Blizzard(5, "Alliance"), nil, "an empty field never shifts the numbers")
    assert(P.BlizzardText(13446, "Alliance"):find("Blizzard", 1, true), "the source is named")
end

function T.test_thinned_history_streams_per_item_and_house()
    -- owner 4.21 P2B.2c: the master's bnet.hist — the launch-to-today thinned daily series + the last 14 days of points with qty
    local ns = setup(true)
    local P = ns.PriceHistory
    local h = P.Hist(13446, "Alliance")
    -- fixture: days "2p,2q,2r,4;" (day 97, min 98, med 99, qty 4) and points "3k,2s,3c,2;" (at 128, min 100, med 120, qty 2)
    eq(#h, 2, "the daily series and the 14-day points, oldest first by their at")
    eq(h[1].at, 128); eq(h[1].min, 100); eq(h[1].median, 120); eq(h[1].qty, 2); eq(h[1].source, "Blizzard")
    eq(h[2].day, 97); eq(h[2].at, 97 * 86400 + 43200); eq(h[2].min, 98); eq(h[2].avg, 99); eq(h[2].max, 99); eq(h[2].close, 99)
    eq(h[2].qty, 4); eq(h[2].daily, true); eq(h[2].source, "Blizzard")
    local n = P.Hist(13446, "Neutral")
    eq(#n, 1, "the Blackwater house streams too"); eq(n[1].day, 120); eq(n[1].qty, 128)
    eq(#P.Hist(13446, "Horde"), 0, "no Horde house")
    eq(#P.Hist(1, "Alliance"), 0, "no such item")
    _G.TorporSimPriceMaster.bnet.hist.Alliance.days[5] = "evil\"..os.exit()"
    _G.TorporSimPriceMaster.bnet.hist.Alliance.points["x\"]]"] = "1,1,1,1;"
    eq(#P.Hist(5, "Alliance"), 0, "a broken row never breaks the rest")
    -- the range merge: the Blizzard history sits under our own points and beside the guild's, sorted by time
    local r = P.Range(13446, "Alliance")
    eq(#r, 3, "the guild day 556 plus the two Blizzard points")
    eq(r[1].at, 128, "oldest first"); eq(r[1].source, "Blizzard")
    eq(r[2].day, 97); eq(r[2].source, "Blizzard")
    eq(r[3].day, 556); eq(r[3].source, "guild")
    -- another realm type: the history is the guild's, nothing streams
    ns = setup(true, "Normal")
    ns.RealmType = function() return "pve" end
    P = ns.PriceHistory
    eq(#P.Hist(13446, "Alliance"), 0)
    eq(#P.Range(13446, "Alliance"), 0)
    ns = setup(false)
    P = ns.PriceHistory
    eq(#P.Hist(13446, "Alliance"), 0, "no feed: an empty history")
    eq(#P.Range(13446, "Alliance"), 0)
end

function T.test_other_realm_type_or_no_feed_is_a_clean_empty_state()
    local ns = setup(true, "Normal")
    ns.RealmType = function() return "pve" end
    eq(ns.PriceHistory.Blizzard(13446, "Alliance"), nil, "the feed is the guild's realm type (pvp)")
    ns = setup(false)
    eq(ns.PriceHistory.Blizzard(13446, "Alliance"), nil)
    eq(ns.PriceHistory.BlizzardText(13446, "Alliance"), nil)
    local CB = ns.Crafts
    eq(CB.Env(nil, {}, "Alliance").auction(13446), nil, "no price from nowhere")
    eq(#ns.Tooltip.providers.price(13446, true), 0, "tooltip: no line")
end

function T.test_crafting_shopping_ah_view_and_tooltip_use_it_after_our_scans()
    local ns = setup(true)
    local CB, A, M = ns.Crafts, ns.AH, ns.Market
    eq(CB.Env(nil, {}, "Alliance").auction(13446), 120, "crafting: the Blizzard median when we have no scan")
    eq(CB.Env(nil, {}, "Neutral").auction(13446), 128, "Blackwater too")
    eq(CB.Env(nil, {}, "Alliance").sell(13446) ~= nil, true, "a crafted item's sell price falls back to it")
    eq(ns.PriceString.SOURCES.blizz(13446, "Alliance"), 120, "price string source blizz")
    -- shopping list: the line is priced from the feed (Alliance 120 vs Blackwater 128: the cheapest house wins)
    ns.Shop.Add(ns.Shop.Lines(), 13446, 3, "hand")
    local rows = ns.Shop.Model()
    eq(rows[1].price, 120); eq(rows[1].best, "Alliance")
    -- AH view (the item detail's note) and the tooltip say where it came from
    assert(M.BlizzNote(13446, "Alliance"):find("Blizzard", 1, true))
    assert(M.BlizzNote(13446, "Neutral"):find("(Blackwater)", 1, true), "Blackwater's line is labelled")
    eq(M.BlizzNote(13444, "Neutral"), nil, "no Blackwater data: never the Alliance price under its name")
    eq(M.BlizzNote(13446, "Horde"), nil, "a Horde AH view gets no Blizzard line")
    local tip = ns.Tooltip.providers.price(13446, true)
    local all = {}
    for _, l in ipairs(tip) do all[#all + 1] = l[1] end
    assert(table.concat(all, "|"):find("Blizzard AH", 1, true), table.concat(all, "|"))
    assert(ns.Tooltip.providers.price(13446, false)[1][1]:find("Blizzard", 1, true), "compact: marked Blizzard")
    -- our own scan wins
    A.Save({ [13446] = { min = 90, median = 100, qty = 5, mv = 95 } }, NOW - 600, "Alliance")
    eq(CB.Env(nil, {}, "Alliance").auction(13446), 95, "our scan first")
end
return T
