-- F389 profit-page rules: scan-age state, station and BoP filters, ignored crafts, cooldown profit per day, per-profession minimums,
-- expected relist deposit (PriceRule.lua rules, Crafts.lua rows) and their John tools. Spec blackthornes-ts.md section R-PROFITRULES.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); _G.TorporSimDB = {}; local ns = Mock.load("Json", "Settings", "PriceRule", "Crafts", "Tools"); return ns end

function T.test_minimums_global_override_blank()
    local ns = load(); local R = ns.PriceRule
    local rules = R.Profit()
    eq(rules.minProfit, 0); eq(rules.staleHours, 24); eq(rules.relists, 1)
    R.SetMin("Tailoring", "profit", 500)          -- override profit only; margin blank -> global
    R.SetMin(nil, "margin", 10)                   -- global margin 10 %
    local p, m = R.MinFor("Tailoring"); eq(p, 500); eq(m, 10)
    p, m = R.MinFor("Alchemy"); eq(p, 0); eq(m, 10, "blank falls back to the global")
    assert(R.Pass(600, 0.10, "Tailoring")); assert(not R.Pass(400, 0.5, "Tailoring"), "profit under the override")
    assert(not R.Pass(600, 0.05, "Tailoring"), "margin under the global")
    R.SetMin("Tailoring", "profit", nil); eq((R.MinFor("Tailoring")), 0, "cleared override")
    R.SetMin("Disenchanting", "profit", 300); eq((R.MinFor("Disenchanting")), 300, "disenchant row")
    assert(not R.Pass(nil, nil, "Tailoring"), "no price never passes a minimum above zero")
end

function T.test_age_state()
    local R = load().PriceRule
    eq(R.Age(1000, false, 1000 + 3600, 24), "ok")
    eq(R.Age(1000, false, 1000 + 25 * 3600, 24), "stale")
    eq(R.Age(1000, true, 1000 + 60, 24), "missed", "a missed item wins over fresh")
    eq(R.Age(nil, false, 5, 24), "stale", "never scanned")
end

function T.test_per_day_and_deposit()
    local R = load().PriceRule
    eq(R.PerDay(1000, 86400), 1000); eq(R.PerDay(1000, 2 * 86400), 500); eq(R.PerDay(1000, nil), 1000 * 1, "default one day")
    eq(R.Deposit(100, { relists = 1.5 }), 150); eq(R.Deposit(100, { relists = 1.5, ignoreDeposit = true }), 0)
end

local function env(over)
    local e = { auction = function(id) return ({ [1] = 100, [11] = 1000 })[id] end, sell = function(id) return ({ [11] = 1000, [12] = 1000 })[id] end,
        cut = 0.05, have = function() return 0 end }
    for k, v in pairs(over or {}) do e[k] = v end
    return e
end
local function recs()
    return { { rec = { s = 1, i = 11, n = "Bolt", r = { 1, 2 } }, prof = "Tailoring", learned = true },
        { rec = { s = 2, i = 12, n = "Bag", r = { 1, 2 }, st = true }, prof = "Tailoring", learned = true },
        { rec = { s = 3, i = 13, n = "Cloak", r = { 1, 2 } }, prof = "Tailoring", learned = true } }
end

function T.test_rows_ignore_station_bop()
    local C = load().Crafts
    local rules = { ignored = { [3] = true }, hideStation = true, hideBoP = true, relists = 1 }
    local e = env({ bop = function(id) return id == 13 end, vendorSell = function() return 50 end, sell = function(id) return 1000 end })
    local rows = C.Rows(recs(), e, {}, { rules = rules, priced = true })
    eq(#rows, 1, "station craft, BoP and ignored craft hidden"); eq(rows[1].rec.s, 1)
    rows = C.Rows(recs(), e, {}, { rules = { relists = 1 }, priced = true }); eq(#rows, 3, "filters off: all three")
    rows = C.Rows(recs(), e, {}, { rules = { ignored = { [3] = true }, relists = 1 }, priced = true }); eq(#rows, 2, "ignore alone")
end

function T.test_bop_never_priced_from_ah()
    local C = load().Crafts
    local e = env({ bop = function() return true end, vendorSell = function() return 300 end, de = function() return 800 end, sell = function() return 5000 end })
    local b = C.Breakdown({ s = 1, i = 11, n = "Bolt", r = { 1, 2 } }, "Tailoring", e, {})
    eq(b.sell, 800, "the higher of vendor and disenchant, not the AH 5000"); eq(b.bop, true); eq(b.cut, 0, "no AH cut on a vendor or DE value")
    e.de = function() return 100 end
    eq(C.Breakdown({ s = 1, i = 11, n = "Bolt", r = { 1, 2 } }, "Tailoring", e, {}).sell, 300, "vendor when higher")
end

function T.test_deposit_subtracted_unless_ignored()
    local C = load().Crafts
    local e = env({ deposit = function() return 40 end, rules = { relists = 2 } })
    local rec = { s = 1, i = 11, n = "Bolt", r = { 1, 2 } }
    local b = C.Breakdown(rec, "Tailoring", e, {})
    eq(b.deposit, 80); eq(b.profit, 1000 - 50 - 200 - 80)
    e.rules = { relists = 2, ignoreDeposit = true }
    eq(C.Breakdown(rec, "Tailoring", e, {}).profit, 1000 - 50 - 200)
end

function T.test_cooldown_profit_per_day_and_rows_fields()
    local C = load().Crafts
    local rec = { s = 5, i = 11, n = "Transmute: Arcanite", r = { 1, 2 }, cd = true, cds = 2 * 86400 }
    local e = env({ cdLeft = function() return 3600 end, seen = function() return { at = 100, missed = false } end, now = function() return 100 + 90000 end,
        rules = { relists = 1, staleHours = 24 } })
    local b = C.Breakdown(rec, "Alchemy", e, {})
    eq(b.perDay, math.floor(b.profit / 2 + 0.5))
    local rows = C.Rows({ { rec = rec, prof = "Alchemy", learned = true } }, e, {}, { priced = true, rules = { relists = 1, staleHours = 24 } })
    eq(rows[1].cdLeft, 3600); eq(rows[1].age, "stale")
end

function T.test_minimums_flag_rows()
    local ns = load(); local C, R = ns.Crafts, ns.PriceRule
    R.SetMin("Tailoring", "profit", 100000)
    local rows = C.Rows(recs(), env(), {}, { priced = true, rules = R.Profit() })
    eq(rows[1].passes, false, "profit under the profession minimum")
    R.SetMin("Tailoring", "profit", 1)
    rows = C.Rows(recs(), env(), {}, { priced = true, rules = R.Profit() }); eq(rows[1].passes, true)
end

function T.test_john_tools()
    local ns = load()
    ns.Crafts.RegisterProfitTools()
    local TL = ns.Tools
    for _, n in ipairs({ "profit.rules", "profit.set_min", "profit.set_filter", "profit.ignore" }) do assert(TL.reg[n], n) end
    TL.reg["profit.set_min"].run({ prof = "Tailoring", field = "profit", value = 250 })
    eq((ns.PriceRule.MinFor("Tailoring")), 250)
    TL.reg["profit.ignore"].run({ spell = 77, on = true }); assert(ns.PriceRule.Profit().ignored[77])
    TL.reg["profit.set_filter"].run({ name = "hideBoP", on = true }); eq(ns.PriceRule.Profit().hideBoP, true)
    eq(TL.reg["profit.rules"].run({}).hideBoP, true)
end
function T.test_show_ignored_lists_them_marked()
    local C = load().Crafts
    local rows = C.Rows(recs(), env(), {}, { priced = true, rules = { ignored = { [1] = true }, relists = 1 }, showIgnored = true })
    local n = 0
    for _, r in ipairs(rows) do if r.ignored then n = n + 1 end end
    eq(n, 1, "the ignored craft is listed and marked")
end
function T.test_station_probe_cached_per_recipe()
    local ns = load()
    local calls = 0
    _G.C_TradeSkillUI = { GetRecipeSchematic = function(id) calls = calls + 1; return { requiredTotem = id == 2 } end }
    local env = ns.Crafts.Env({ profs = {} }, {}, "Alliance")
    eq(env.station({ s = 2 }), true); eq(env.station({ s = 2 }), true); eq(env.station({ s = 1 }), false)
    eq(calls, 2, "one schematic read per recipe, not per refresh row")
end
return T
