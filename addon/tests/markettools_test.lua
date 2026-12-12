-- MarketTools.lua (F094): John's read tools for Blackwater arbitrage, the undercut / liquidity advice and the cheapest times of the week.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = os.time({ year = 2026, month = 12, day = 1, hour = 12 })
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(db)
    Mock.reset()
    _G.print = function() end
    _G.time = function(t) if t then return os.time(t) end return NOW end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetRealmName = function() return "Realm" end
    _G.TorporSimDB = db or {}
    return Mock.load("Json", "Settings", "AH", "PriceHistory", "PriceRule", "Market", "Tools", "MarketTools")
end
local function scans(fac, neu) return { ah = { ["Realm-Alliance"] = fac, ["Realm-Neutral"] = neu } } end
-- s = 3: three sellers back each sell price (Market's RMT guard: one seller's listings never set it)
local function store(key, at, items, dist)
    for _, e in pairs(items) do e.s = e.s or 3 end
    return { realm = "Realm", ah = key, faction = key, at = at, items = items, dist = dist or {}, hist = {} }
end

function T.test_registers_three_read_tools_none_protected()
    local ns = setup()
    ns.MarketTools.RegisterTools()
    for _, n in ipairs({ "market.flips", "market.advice", "market.cheapest" }) do
        local d = ns.Tools.reg[n]
        assert(d, n .. " missing"); eq(d.kind, "read", n)
        assert(not ns.Tools.ProtectedName(n), n)
    end
end

function T.test_flips_blackwater_both_ways_with_the_neutral_cut()
    local db = scans(
        store("Alliance", NOW, { [10] = { min = 100, mv = 120, qty = 50 }, [11] = { min = 5000, mv = 5200, qty = 40 } }, { [10] = { 100, 7 } }),
        store("Neutral", NOW, { [10] = { min = 300, mv = 400, qty = 30 }, [11] = { min = 4000, mv = 4100, qty = 40 } }))
    local ns = setup(db); ns.MarketTools.RegisterTools()
    local r = ns.Tools.reg["market.flips"].run({ dir = "both" })
    eq(r.n, 2, "two flips"); eq(r.list[1].i, 10, "best total first (240 x 7 against 940)")
    local r2 = ns.Tools.reg["market.flips"].run({ dir = "toNeu" })
    eq(r2.n, 1); eq(r2.list[1].i, 10); eq(r2.list[1].b, "A"); eq(r2.list[1].s, "N")
    eq(r2.list[1].e, 400 * 0.85 - 100, "15% Blackwater cut")
    local r3 = ns.Tools.reg["market.flips"].run({ dir = "toFac" })
    eq(r3.n, 1); eq(r3.list[1].i, 11, "buy on Blackwater, sell on the faction AH"); eq(r3.list[1].b, "N")
end

function T.test_flips_say_which_scan_is_missing()
    local ns = setup(scans(store("Alliance", NOW, {}), nil)); ns.MarketTools.RegisterTools()
    local r = ns.Tools.reg["market.flips"].run({})
    eq(r.n, 0); eq(r.missing, "Neutral")
end

function T.test_advice_undercut_and_unknown_item()
    local db = scans(store("Alliance", NOW, { [10] = { min = 1000, mv = 1100, qty = 20 } }), store("Neutral", NOW, {}))
    local ns = setup(db); ns.MarketTools.RegisterTools()
    local r = ns.Tools.reg["market.advice"].run({ item = 10 })
    eq(r.item, 10); eq(r.price, 1100, "the usual price is over the undercut: post at the usual"); eq(r.why, "avg"); eq(r.lowest, 1000)
    local none = ns.Tools.reg["market.advice"].run({ item = 99 })
    eq(none.price, nil, "unknown item: no price"); eq(none.verdict, "thin")
end

function T.test_cheapest_needs_history_and_reports_learning()
    local ns = setup(scans(store("Alliance", NOW, {}), store("Neutral", NOW, {}))); ns.MarketTools.RegisterTools()
    local r = ns.Tools.reg["market.cheapest"].run({ item = 10 })
    eq(r.item, 10); eq(r.best, nil, "no hourly scans"); eq(r.learning, true)
    ns.PriceHistory.HourOfWeek = function() return {}, 9, 6, { wday = 3, hour = 4, rel = 0.9 } end
    local r2 = ns.Tools.reg["market.cheapest"].run({ item = 10, ah = "Neutral" })
    eq(r2.best.wday, 3); eq(r2.best.hour, 4); eq(r2.best.pct, -10); eq(r2.learning, false)
end

function T.test_results_fit_the_john_strip()
    local items, dist = {}, {}
    for i = 1, 6 do items[100000 + i] = { min = 1000000 + i, mv = 1100000, qty = 900 } end
    local neu = {}
    for i = 1, 6 do neu[100000 + i] = { min = 9000000 + i, mv = 9100000, qty = 900 } end
    local ns = setup(scans(store("Alliance", NOW, items), store("Neutral", NOW, neu))); ns.MarketTools.RegisterTools()
    local r = ns.Tools.reg["market.flips"].run({})
    eq(#r.list, 2, "default two rows")
    assert(#ns.Json.encode(r) <= ns.Tools.RESULT_MAX, "flips too big: " .. #ns.Json.encode(r))
    local full = { item = 1234567, price = 123456789, why = "undercut", lowest = 123456789, avg = 123456789, floor = 123456789, verdict = "split", demand = "Some", vel = 123.4 }
    ns.PriceRule.Suggest = function() return full.price, { why = full.why, lowest = full.lowest, avg = full.avg, floor = full.floor, key = "Alliance" } end
    ns.PriceRule.BuyAdvice = function() return { verdict = full.verdict } end
    ns.PriceHistory.Demand = function() return full.demand, full.vel end
    local a = ns.Tools.reg["market.advice"].run({ item = full.item })
    assert(#ns.Json.encode(a) <= ns.Tools.RESULT_MAX, "advice too big: " .. #ns.Json.encode(a))
end

function T.test_flips_n_is_clamped_and_worst_case_fits()
    local items, neu = {}, {}
    for i = 1, 6 do items[100000 + i] = { min = 1, mv = 1100000, qty = 900 }; neu[100000 + i] = { min = 999999999, mv = 999999999, qty = 99999 } end
    local ns = setup(scans(store("Alliance", NOW, items), store("Neutral", NOW, neu))); ns.MarketTools.RegisterTools()
    local r = ns.Tools.reg["market.flips"].run({ n = 5 })
    eq(#r.list, 2, "n = 5 clamped to 2")
    eq(ns.Tools.reg["market.flips"].args.n.max, 2, "arg max")
    assert(#ns.Json.encode(r) <= ns.Tools.RESULT_MAX, "n=5 too big: " .. #ns.Json.encode(r))
    ns.Market.Flips = function() local t = {}; for i = 1, 3 do t[i] = { id = 1234567 + i, buy = "Alliance", sell = "Neutral", each = 2147483647, qty = 99999, margin = 123456, warn = true } end return t end
    local w = ns.MarketTools.Flips("both", 5)
    eq(#w.list, 2); eq(w.list[1].m, 9999, "margin capped")
    assert(#ns.Json.encode(w) <= ns.Tools.RESULT_MAX, "worst case too big: " .. #ns.Json.encode(w))
end

function T.test_advice_survives_a_throwing_suggest()
    local ns = setup(scans(store("Alliance", NOW, {}), store("Neutral", NOW, {}))); ns.MarketTools.RegisterTools()
    ns.PriceRule.Suggest = function() error("boom") end
    local r = ns.Tools.reg["market.advice"].run({ item = 10 })
    eq(r.verdict, "thin")
end

return T
