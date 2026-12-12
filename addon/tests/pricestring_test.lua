-- PriceString.lua (F373, spec tsm-ah-money.md M3/M4): one parser/evaluator for price strings. Money, named sources, percent,
-- + - * / with precedence, min/max/avg/first/round/ifgt/iflt/check, errors with position at save, a compiled tree (no loadstring),
-- no TSM source, depth cap, cache per item per scan, and John's read tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...)
    Mock.reset()
    _G.print = function() end
    return Mock.load("Json", "Settings", ...)
end
local PS = load("PriceString").PriceString
-- a fixed source table: mv 100s, lowest 90s, avg7 none, mv of item 2 = 5s
local function get(name, id)
    if name == "mv" then return id == 2 and 500 or 10000 end
    if name == "lowest" then return 9000 end
    if name == "vendorsell" then return 250 end
    return nil
end
local function val(s, id) local tree = assert(PS.Compile(s)); return PS.Eval(tree, id or 1, get) end
local function err(s) local tree, e = PS.Compile(s); assert(not tree, s .. " should not compile"); return e end

function T.test_parse_money()
    eq(val("5g20s"), 52000, "5g20s")
    eq(val("75s"), 7500, "75s")
    eq(val("30c"), 30, "30c")
    eq(val("1g2s3c"), 10203, "1g2s3c")
    eq(val("1234"), 1234, "bare number is copper")
    eq(val("5G20S"), 52000, "case does not matter")
    eq(val("  5g  "), 50000, "spaces")
end

function T.test_percent()
    eq(val("90% mv"), 9000, "90% mv")
    eq(val("90%mv"), 9000, "no space")
    eq(val("50% (mv + lowest)"), 9500, "percent of a bracket")
    eq(val("110% max(mv, lowest)"), 11000, "percent of a function")
    eq(val("90% mv + 5g"), 59000, "percent binds to its value, not the sum")
end

function T.test_precedence()
    eq(val("1 + 2 * 3"), 7)
    eq(val("(1 + 2) * 3"), 9)
    eq(val("10 - 4 - 3"), 3, "left to right")
    eq(val("100 / 10 / 2"), 5)
    eq(val("-5 + 10"), 5, "unary minus")
    eq(val("mv - 1"), 9999)
    eq(val("mv / 0"), nil, "divide by zero is no value")
    eq(val("mv + avg7"), nil, "no value poisons arithmetic")
end

function T.test_first_and_skip_nil()
    eq(val("first(avg7, mv)"), 10000, "first with a value")
    eq(val("first(avg7, median7)"), nil, "none has a value")
    eq(val("min(mv, lowest, avg7)"), 9000, "min skips no value")
    eq(val("max(avg7, lowest)"), 9000, "max skips no value")
    eq(val("avg(mv, lowest, avg7)"), 9500, "avg skips no value")
    eq(val("min(avg7, median7)"), nil, "all none -> none")
    eq(val("round(1234, 100)"), 1200, "round to a step")
    eq(val("round(1250, 100)"), 1300, "half up")
    eq(val("round(12.6)"), 13, "round to a copper")
end

function T.test_ifgt()
    eq(val("ifgt(mv, lowest, 1g, 2g)"), 10000, "mv > lowest -> then")
    eq(val("ifgt(lowest, mv, 1g, 2g)"), 20000, "else")
    eq(val("iflt(lowest, mv, 1g, 2g)"), 10000, "iflt then")
    eq(val("ifgt(lowest, mv, 1g)"), nil, "no else -> no value")
    eq(val("ifgt(avg7, mv, 1g, 2g)"), nil, "a compare with no value -> no value")
    eq(val("check(mv - lowest, 1g, 2g)"), 10000, "check: x > 0")
    eq(val("check(lowest - mv, 1g, 2g)"), 20000, "check: x <= 0")
end

function T.test_source_of_another_item()
    eq(val("mv(2)"), 500, "mv of item 2")
    eq(val("2 * mv(2) + mv"), 11000)
    assert(err("mv(abc)"):find("item id", 1, true))
end

function T.test_unknown_source_error_pos()
    eq(err("90% mvv"), "unknown source 'mvv' at 5")
    eq(err("mvv"), "unknown source 'mvv' at 1")
    eq(err(""), "empty price string")
    eq(err("mv +"), "missing a value at 5")
    eq(err("(mv"), "missing ')' at 4")
    eq(err("mv mv"), "unexpected 'mv' at 4")
    eq(err("5x"), "unexpected 'x' at 2")
    eq(err("round()"), "round needs 1 or 2 values at 1")
    eq(err("ifgt(1, 2)"), "ifgt needs 3 or 4 values at 1")
    eq(err("90%"), "missing a value at 4")
    eq(err("mv & 1"), "unexpected '&' at 4")
    -- no TSM price sources: their names are unknown here
    for _, n in ipairs({ "dbmarket", "dbminbuyout", "dbregionmarketavg", "dbhistorical", "tsm" }) do
        eq(err(n), "unknown source '" .. n .. "' at 1", n)
    end
    local ok, e = PS.Check("min(mv, 90% lowest")
    eq(ok, false); eq(e, "missing ')' at 19")
    eq((PS.Check("first(mv, avg7) * 2")), true)
end

function T.test_no_loadstring()
    local ls, ld = _G.loadstring, _G.load
    _G.loadstring = function() error("loadstring used") end
    _G.load = function() error("load used") end
    local ok, e = pcall(function()
        local tree = assert(PS.Compile("ifgt(mv, lowest, 95% max(mv, lowest), first(avg7, mv)) + round(5g20s / 3, 1s)"))
        return PS.Eval(tree, 1, get)
    end)
    _G.loadstring, _G.load = ls, ld
    assert(ok, tostring(e))
    eq(e, 9500 + 17300, "tree evaluates")
    eq(type(PS.Compile("mv")), "table", "a tree, not a function")
end

function T.test_every_named_source_compiles()
    for _, n in ipairs({ "lowest", "mv", "avg1", "avg7", "avg14", "avg30", "median7", "guild", "blizz", "umbral", "imported",
        "vendorsell", "vendorbuy", "craftcost", "avgbuy", "avgsell", "lastsell", "disenchant", "my" }) do
        assert(PS.Compile(n), n)
        assert(PS.SOURCES[n], n .. " has a reader")
    end
end

function T.test_depth_cap()
    -- a source that evaluates a price string (an operation's field, later F376) goes one level deeper; past 5 it is no value
    local calls = 0
    local function deep(name, id, depth)
        calls = calls + 1
        if name == "my" then return PS.Eval(PS.Compile("my + 1"), id, deep, depth + 1) end
    end
    eq(PS.Eval(PS.Compile("my"), 1, deep), nil, "a cycle stops at the cap")
    assert(calls <= 6, "stopped after the cap, calls " .. calls)
end

function T.test_value_reads_scans_and_caches_per_scan()
    local ns = load("AH", "PriceHistory", "PriceRule", "PriceString")
    local P = ns.PriceString
    _G.time = function() return 1800000000 end -- one minute bucket for the whole test (the cache also ages out per minute)
    _G.GetRealmName = function() return "R" end
    _G.TorporSimDB = _G.TorporSimDB or {}
    _G.TorporSimDB.ah = { ["R-Alliance"] = { realm = "R", ah = "Alliance", at = 100, items = { [2589] = { min = 90, median = 95, qty = 10, mv = 100 } } } }
    _G.TorporSimDB.myPrice = { [2589] = 777 }
    eq(P.Value("lowest", 2589, "Alliance"), 90, "lowest from the scan")
    eq(P.Value("mv", 2589, "Alliance"), 100, "mv from the scan")
    eq(P.Value("my", 2589, "Alliance"), 777, "My price")
    eq(P.Value("110% mv", 2589, "Alliance"), 110)
    eq(P.Value("blizz", 2589, "Alliance"), nil, "no feed in the addon yet: no value, not 0")
    local v, e = P.Value("mvv", 2589, "Alliance")
    eq(v, nil); eq(e, "unknown source 'mvv' at 1")
    -- same scan: cached; a new scan (at changes) reads again
    _G.TorporSimDB.ah["R-Alliance"].items[2589].mv = 200
    eq(P.Value("mv", 2589, "Alliance"), 100, "cached for this scan")
    _G.TorporSimDB.ah["R-Alliance"].at = 200
    eq(P.Value("mv", 2589, "Alliance"), 200, "new scan, new value")
    eq(P.Value("my", 2589, "Alliance"), 777)
    ns.PriceRule.SetMy(2589, 999) -- a new My price shows at once, not at the next scan
    eq(P.Value("my", 2589, "Alliance"), 999, "My price change flushes")
end

function T.test_round_step_with_no_value_is_no_value()
    eq(val("round(1234, avg7)"), nil, "a step with no value poisons, not step 1")
end

function T.test_ledger_sources_last_30_days()
    local DAY, NOW = 86400, 1800000000
    local ns = load("AH", "PriceHistory", "Ledger", "PriceRule", "PriceString")
    _G.time = function() return NOW end
    _G.GetRealmName = function() return "R" end
    _G.TorporSimDB = { ph = { sales = {
        { k = "sold", id = 7, q = 1, u = 9000, at = NOW - 60 * DAY, c = "Me-R" },
        { k = "sold", id = 7, q = 1, u = 100, at = NOW - DAY, c = "Me-R" } } },
        ledger = { bought = { { t = NOW - 60 * DAY, id = 7, q = 1, paid = 9000 }, { t = NOW - DAY, id = 7, q = 1, paid = 100 } } } }
    local P = ns.PriceString
    eq(P.Value("avgsell", 7), 100, "avgsell: older than 30 days left out")
    eq(P.Value("avgbuy", 7), 100, "avgbuy: older than 30 days left out")
    eq(P.Value("lastsell", 7), 100)
end

function T.test_cache_refreshes_without_a_scan()
    local NOW = 1800000000
    local ns = load("AH", "PriceHistory", "PriceRule", "PriceString")
    _G.time = function() return NOW end
    _G.GetRealmName = function() return "R" end
    _G.TorporSimDB = {}
    local P = ns.PriceString
    eq(P.Value("vendorbuy", 7), nil, "nothing seen yet")
    _G.TorporSimDB.vendorSeen = { [7] = 40 }
    NOW = NOW + 120
    eq(P.Value("vendorbuy", 7), 40, "no AH scan at all: the cache still ages out")
end

function T.test_john_tools()
    local ns = load("Tools", "PriceString")
    local TL = ns.Tools
    local r = TL.Call("price.check", { text = "90% mvv" })
    assert(r.ok, tostring(r.err)); eq(r.r.ok, false); eq(r.r.err, "unknown source 'mvv' at 5")
    r = TL.Call("price.check", { text = "first(mv, avg7)" })
    eq(r.r.ok, true)
    r = TL.Call("price.sources", {})
    assert(r.ok and #r.r >= 19, "sources listed")
    r = TL.Call("price.value", { text = "5g20s", item = 2589 })
    assert(r.ok, tostring(r.err)); eq(r.r.value, 52000)
    for _, n in ipairs({ "price.check", "price.sources", "price.value" }) do eq(TL.reg[n].kind, "read", n) end
end

return T
