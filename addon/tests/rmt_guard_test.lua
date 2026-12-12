-- 4.20.1 RMT guard (Market.Guarded): gold-seller transfer listings (in game 2026-12-12: Scroll of Agility and Scroll of Strength
-- bought on Blackwater for 10s / 1.9s and "sold" on the Alliance AH at 90g; Flask of Stormwind Tawny 8s -> 40g) are not a market.
-- Fixtures: the owner's own SavedVariables (history, TSM) for those three items, with the 90g / 40g listings of the screenshot.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1797200000
local H, DAY = 3600, 86400
local AGI, STR, FLASK, DREAM = 3012, 954, 2593, 13463

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.print = function() end
    _G.time = function(t) if t then return os.time(t) end return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetRealmName = function() return "Realm" end
    _G.GetItemInfo = function(id) local v = opts.vendor and opts.vendor[id]; if v then return "Item", "link", 1, 1, 1, "Trade", "x", 20, "", 0, v end end
    local ns = Mock.load("Json", "Settings", "Codec", "Comm", "AH", "PriceHistory", "PriceRule", "PriceString", "GuildPrices", "Market", "Tooltip")
    -- TSM 14-day market values from the guild pack (TorporSim_Guild/Prices.lua, 2026-12-12)
    local tsm = opts.noTsm and {} or { [AGI] = { m = 690, h = 296 }, [STR] = { m = 323, h = 172 }, [FLASK] = { m = 87, h = 114 }, [DREAM] = { m = 5500 } }
    ns.GD = { Data = function() return { tsm = { at = NOW - DAY, p = tsm } } end }
    return ns
end

-- {at, min, median, qty, mv}
local function hp(ago, min, med, qty, mv) return { NOW - ago, min, med, qty, mv } end
local function fixtures(opts)
    opts = opts or {}
    local noHist = opts.noHist
    local fac = { realm = "Realm", ah = "Alliance", faction = "Alliance", at = NOW, full = true,
        items = {
            [AGI] = { min = 900000, median = 900000, mv = 900000, qty = 3, n = 3, s = 1 },
            [STR] = { min = 900000, median = 900000, mv = 900000, qty = 2, n = 2, s = 1 },
            [FLASK] = { min = 400101, median = 400101, mv = 400101, qty = 8, n = 4, s = 1 },
            -- a real market with one RMT bucket on top: 10 sellers at 48-51s, one at 90g
            [DREAM] = { min = 4843, median = 900000, mv = 900000, qty = 40, n = 9, s = 10 },
        },
        dist = { [AGI] = { 900000, 3 }, [STR] = { 900000, 2 }, [FLASK] = { 400101, 8 }, [DREAM] = { 4843, 5, 4900, 6, 5100, 8, 900000, 21 } },
        hist = noHist and {} or {
            [AGI] = { hp(3 * DAY, 1119, 1149, 127, nil), hp(3 * DAY - 2 * H, 700, 1000, 147, 841), hp(3 * DAY - 3 * H, 699, 999, 77, 699), hp(DAY, 348, 370, 134, 349), hp(0, 900000, 900000, 3, 900000) },
            [STR] = { hp(3 * DAY, 421, 523, 103, nil), hp(3 * DAY - 2 * H, 300, 401, 182, 317), hp(3 * DAY - 3 * H, 197, 348, 226, 226), hp(DAY, 198, 229, 94, 201), hp(0, 900000, 900000, 2, 900000) },
            [FLASK] = { hp(3 * DAY, 79, 79, 3, nil), hp(3 * DAY - 2 * H, 79, 79, 8, 79), hp(3 * DAY - 3 * H, 79, 79, 13, 79), hp(0, 400101, 400101, 8, 400101) },
            [DREAM] = { hp(3 * DAY, 6196, 6998, 2479, nil), hp(2 * DAY, 6190, 6885, 2617, 6281), hp(DAY, 6111, 6600, 6948, 6116), hp(0, 4843, 900000, 40, 900000) },
        } }
    -- Blackwater: a browse scan 3 days old (no sellers, one bucket each)
    local neu = { realm = "Realm", ah = "Neutral", faction = "Neutral", at = NOW - 3 * DAY,
        items = { [AGI] = { min = 1000, median = 1000, mv = 1000, qty = 84 }, [STR] = { min = 198, median = 198, mv = 198, qty = 11 }, [FLASK] = { min = 800, median = 800, mv = 800, qty = 22 }, [DREAM] = { min = 6500, median = 6500, mv = 6500, qty = 1448 } },
        dist = { [AGI] = { 1000, 84 }, [STR] = { 198, 11 }, [FLASK] = { 800, 22 }, [DREAM] = { 6500, 1448 } },
        hist = { [AGI] = { hp(3 * DAY, 1000, 1000, 84, 1000) }, [STR] = { hp(3 * DAY, 198, 198, 11, 198) }, [FLASK] = { hp(3 * DAY, 800, 800, 22, 800) }, [DREAM] = { hp(3 * DAY, 6500, 6500, 1448, 6500) } } }
    _G.TorporSimDB = { ah = { ["Realm-Alliance"] = fac, ["Realm-Neutral"] = neu } }
    return fac, neu
end

local function find(rows, id) for _, r in ipairs(rows) do if r.id == id then return r end end end

function T.test_rmt_listings_make_no_flip()
    local M = setup().Market
    local fac, neu = fixtures()
    local all = M.Flips(fac, neu, { t = NOW })
    for _, id in ipairs({ AGI, STR, FLASK }) do
        local x = find(all, id)
        assert(not x, id .. ": flip to a gold-seller listing at " .. tostring(x and x.price))
    end
    -- the same with no history (TSM alone) and with neither (the vendor price alone)
    M = setup().Market; fac, neu = fixtures({ noHist = true })
    for _, id in ipairs({ AGI, STR, FLASK }) do assert(not find(M.Flips(fac, neu, { t = NOW }), id), id .. " (TSM only)") end
    M = setup({ noTsm = true, vendor = { [AGI] = 25, [STR] = 25, [FLASK] = 10 } }).Market; fac, neu = fixtures({ noHist = true })
    for _, id in ipairs({ AGI, STR, FLASK }) do assert(not find(M.Flips(fac, neu, { t = NOW }), id), id .. " (vendor only)") end
end

function T.test_thresholds_and_reference()
    local M = setup().Market
    assert(M.RMT_X == 10 and M.RMT_VENDOR_X == 500 and M.RMT_FLOOR == 10000 and M.BACK_X == 2 and M.FLIP_MIN_SELLERS == 3)
    -- median of the earlier history (the scan's own point left out), the lower of history and TSM, the vendor price last
    local h = { hp(3 * DAY, 0, 79, 3, nil), hp(2 * DAY, 0, 79, 8, 79), hp(0, 0, 400101, 8, 400101) }
    assert(M.RefValue(h, NOW) == 79)
    assert(M.RefValue(h, NOW, 60) == 60)
    assert(M.RefValue({ h[3] }, NOW, nil, 10) == 10 and select(2, M.RefValue({}, NOW, nil, 10)) == true)
    assert(M.RefValue({ hp(20 * DAY, 0, 5, 1, 5), hp(19 * DAY, 0, 5, 1, 5) }, NOW) == nil, "older than 14 days: no reference")
    assert(M.RefValue({}, NOW) == nil)
    -- the cap: 10x a market reference, 500x a vendor one, never under 1g
    local g = M.Guarded({ min = 9000, median = 9000, mv = 9000, at = NOW }, h)
    assert(g.cap == 10000 and g.min == 9000 and not g.rmt, "a 90s listing on a 79c item stays under the 1g floor")
    g = M.Guarded({ min = 400101, mv = 400101, qty = 8, at = NOW }, h)
    assert(g.min == nil and g.mv == nil and g.rmt.price == 400101 and g.rmt.qty == 8)
    g = M.Guarded({ min = 5000, mv = 5000, at = NOW }, {}, nil, 300)
    assert(g.cap == 10000 and g.min == 5000)
    g = M.Guarded({ min = 20000, mv = 20000, at = NOW }, {}, nil, 1500)
    assert(g.cap == 15000 and g.min == nil, "TSM 15s: over 1.5g ignored")
    g = M.Guarded({ min = 20000, mv = 20000, at = NOW }, {}, nil, nil, function() return 100 end)
    assert(g.cap == 50000 and g.min == 20000 and g.refVendor, "vendor 1s: up to 5g")
    -- nothing known: nothing ignored
    g = M.Guarded({ min = 900000, mv = 900000, at = NOW }, {})
    assert(g.min == 900000 and g.cap == nil)
end

function T.test_a_real_market_keeps_its_prices_under_the_rmt_bucket()
    local M = setup().Market
    local fac = fixtures()
    local g = M.GuardedAt(fac, DREAM)
    assert(g.min == 4843 and g.median == 4900 and g.rmt.price == 900000, tostring(g.median))
    assert(g.mv == 4843, "market value: the cheapest 15% under the cap " .. tostring(g.mv))
end

function T.test_one_seller_never_sets_the_sell_price()
    local M = setup({ noTsm = true }).Market
    -- no history, no TSM, no vendor price: 2s on Blackwater, 9s on the Alliance AH. One seller: no flip; three: a flip
    local function sides(s)
        return { ah = "Alliance", at = NOW, items = { [7] = { min = 900, median = 900, mv = 900, qty = 9, s = s } }, hist = {} },
            { ah = "Neutral", at = NOW, items = { [7] = { min = 200, median = 200, mv = 200, qty = 9 } }, hist = {} }
    end
    assert(#M.Flips(sides(1)) == 0 and #M.Flips(sides(nil)) == 0, "one seller or unknown sellers, nothing behind the price")
    local x = M.Flips(sides(3))[1]
    assert(x and x.id == 7 and x.price == 900)
    -- history behind it: up to 2x its median; above that (and under the RMT cap) not backed
    local fac, neu = sides(1)
    fac.hist[7] = { hp(2 * DAY, 800, 800, 5, 800), hp(DAY, 850, 850, 5, 850), hp(0, 900, 900, 9, 900) }
    assert(#M.Flips(fac, neu) == 1, "backed by history")
    fac.items[7].mv, fac.items[7].min, fac.items[7].median = 2000, 2000, 2000
    assert(#M.Flips(fac, neu) == 0, "2.4x the history median, one seller: no flip")
end

function T.test_detail_list_and_post_price_share_the_guard()
    local ns = setup()
    local M, R = ns.Market, ns.PriceRule
    fixtures()
    local fac = _G.TorporSimDB.ah["Realm-Alliance"]
    -- the detail pane: Lowest and Market empty, and the listing named
    local m = M.Model(FLASK, { scan = fac, tsm = M.TSM(FLASK, "Alliance"), now = NOW })
    assert(m.min == nil and m.mv == nil and m.rmt and m.rmt.price == 400101, "detail")
    assert(M.Plain(M.RmtText({ { key = "Alliance", rmt = m.rmt } })) == "RMT-like listing ignored: Alliance 40.0g", M.Plain(M.RmtText({ { key = "Alliance", rmt = m.rmt } })))
    assert(M.RmtText({ { key = "Alliance" } }) == nil)
    -- the list: the same Lowest
    local rows = M.Rows(fac, {})
    local r = find(rows, FLASK)
    assert(r and r.min == nil and r.rmt, "list Lowest")
    assert(find(rows, DREAM).min == 4843 and find(rows, DREAM).mv < 10000, "a real market keeps its Lowest")
    -- the suggested post price: the history average (79c), never 40g - 1c
    local p, s = R.Suggest(FLASK, "Alliance")
    assert(p == 79 and s.lowest == nil and s.rmt, "post price " .. tostring(p))
    p = R.Suggest(AGI, "Alliance")
    assert(p and p < 2000, "Scroll of Agility posts near its history, not at 90g: " .. tostring(p))
end

-- review 4.20.1: the list and flips never ask the client to load items for a vendor price (the WARM throttle), and the
-- reference is worked out once per scan
function T.test_list_passes_load_no_items()
    local M = setup({ noTsm = true }).Market
    local asked = 0
    _G.C_Item = { RequestLoadItemDataByID = function() asked = asked + 1 end, GetItemInfo = function() return nil end }
    local fac, neu = fixtures({ noHist = true })
    M.Rows(fac, {}); M.Flips(fac, neu, { t = NOW })
    assert(asked == 0, asked .. " item loads from a list pass")
    M.Model(FLASK, { scan = fac, now = NOW })
    assert(asked >= 1, "the detail pane may ask for the one item it shows")
    _G.C_Item = nil
end

-- round 3: the item tooltip, price strings and the guild price share read through the same guard
function T.test_tooltip_price_strings_and_guild_share_are_guarded()
    local ns = setup()
    local M, PS, GP = ns.Market, ns.PriceString, ns.GuildPrices
    fixtures()
    local fac = _G.TorporSimDB.ah["Realm-Alliance"]
    -- tooltip: "Market 79c", never 40g
    local tip = table.concat(M.TipLines(FLASK, true), " | ")
    assert(not M.Plain(tip):find("40g", 1, true) and M.Plain(tip):find("79c", 1, true), M.Plain(tip))
    tip = M.Plain(table.concat(M.TipLines(AGI, true), " | "))
    assert(not tip:find("90", 1, true), tip)
    -- price strings: lowest / mv of an RMT-only item are none; a real market keeps its lowest
    assert(PS.SOURCES.lowest(FLASK, "Alliance") == nil and PS.SOURCES.mv(FLASK, "Alliance") == nil, tostring(PS.SOURCES.lowest(FLASK, "Alliance")))
    assert(PS.SOURCES.lowest(DREAM, "Alliance") == 4843 and PS.SOURCES.mv(DREAM, "Alliance") < 10000)
    -- the tooltip's price line (Tooltip's "price" provider: the line the player sees), short and full
    local TP = ns.Tooltip and ns.Tooltip.providers and ns.Tooltip.providers.price
    assert(TP, "Tooltip price provider")
    for _, full in ipairs({ false, true }) do
        for _, id in ipairs({ FLASK, AGI, STR }) do
            local l = {}
            for _, x in ipairs(TP(id, full)) do l[#l + 1] = x[1] end
            local t = M.Plain(table.concat(l, " | "))
            assert(not t:find("40g", 1, true) and not t:find("90g", 1, true), id .. ": " .. t)
        end
    end
    assert(M.Price(FLASK) == 79 and M.PriceAt(FLASK) == 79, tostring(M.Price(FLASK)))
    -- averages of price strings: a point with a real lowest and an RMT-lifted market value is cut to its lowest
    _G.TorporSimDB.ph = nil
    ns.PriceHistory.Record(fac, { [DREAM] = { min = 4843, median = 900000, qty = 40, mv = 900000 } }, NOW)
    local a7 = PS.SOURCES.avg7(DREAM, "Alliance")
    assert(a7 and a7 < 10000, "avg7 " .. tostring(a7))
    -- the Blizzard AH feed (F296): a feed whose lowest is the gold seller's listing is no price; a lifted median is cut
    local E = ns.PriceHistory.E36
    _G.TorporSimPriceMaster = { bnet = { at = NOW, ah = { Alliance = { [FLASK] = E(400101) .. "," .. E(400101) .. "," .. E(8) .. ",0,0",
        [DREAM] = E(4843) .. "," .. E(900000) .. "," .. E(40) .. ",0," .. E(900000) } } } }
    assert(ns.PriceHistory.Blizzard(FLASK, "Alliance") == nil, "Blizzard feed 40g")
    local bz = ns.PriceHistory.Blizzard(DREAM, "Alliance")
    assert(bz and bz.min == 4843 and bz.median == 4843 and bz.m14 == 4843, "Blizzard feed median")
    _G.TorporSimPriceMaster = nil
    -- the guild share: no 40g / 90g prices sent; Dreamfoil sent with its guarded market value
    local sent = GP.Sane("Alliance", fac.items)
    assert(sent[FLASK] == nil and sent[AGI] == nil and sent[STR] == nil, "RMT prices shared")
    assert(sent[DREAM] and sent[DREAM].min == 4843 and sent[DREAM].mv < 10000, "real market shared")
end

function T.test_scan_counts_distinct_sellers()
    local A = setup().AH
    local acc = {}
    A.Add(acc, 7, 1, 100, "Bo"); A.Add(acc, 7, 2, 300, "Bo"); A.Add(acc, 7, 1, 120, "Aki"); A.Add(acc, 8, 1, 50)
    local items = A.Summarize(acc)
    assert(items[7].s == 2 and items[8].s == nil, tostring(items[7].s))
end

return T
