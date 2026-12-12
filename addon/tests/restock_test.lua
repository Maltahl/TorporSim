-- Queue.lua restock (F380, spec tsm-ah-money.md M5): craft operations (min profit, restock N / max M, sell price string) fill the
-- craft queue with reasons; mats minus have go to Shopping with the mat group's shop max; per-line and total profit after the 5% cut
-- and the deposit; John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a pure env: stock, price-string values, craft cost and deposit per item
local function env(o)
    return {
        stock = function(id) return (o.stock or {})[id] or 0 end,
        value = function(text, id) local t = (o.values or {})[text]; return type(t) == "table" and t[id] or t end,
        cost = function(id) return (o.cost or {})[id] end,
        deposit = function(id, qty) return ((o.dep or {})[id] or 0) * qty end,
    }
end
local OP = { minProfit = "min", sell = "sell", restock = 10, maxCraft = 0 }
local function cand(id, op) return { id = id, spellId = id * 10, name = "Item" .. id, op = op or OP } end

function T.test_restock_qty()
    local Q = (Mock.reset() or Mock.load("Queue")).Queue
    local e = env({ stock = { [1] = 2, [2] = 0, [3] = 12 }, values = { min = 100, sell = 10000 }, cost = { [1] = 5000, [2] = 5000, [3] = 5000 } })
    local capped = { minProfit = "min", sell = "sell", restock = 10, maxCraft = 4 }
    local lines, skipped = Q.Restock({ cand(1), cand(2, capped), cand(3) }, e)
    eq(#lines, 2)
    eq(lines[1].qty, 8, "N minus stock")
    assert(lines[1].why:find("have 2 of 10"), lines[1].why)
    assert(lines[1].why:find("profit"), lines[1].why)
    eq(lines[1].spellId, 10); eq(lines[1].restock, true)
    eq(lines[2].qty, 4, "capped at max M")
    eq(#skipped, 1); eq(skipped[1].id, 3); assert(skipped[1].why:find("have 12 of 10"), skipped[1].why)
    local none = Q.Restock({ cand(1, { minProfit = "min", sell = "sell", restock = 0, maxCraft = 0 }) }, e)
    eq(#none, 0, "restock 0 = off")
end

-- a recipe that makes 3 a cast (Coarse Dynamite): restock and profit count items, the queue line counts casts
function T.test_restock_multi_output()
    local Q = (Mock.reset() or Mock.load("Queue")).Queue
    local e = env({ values = { min = 100, sell = 10000 }, cost = { [1] = 5000 } })
    local c = cand(1); c.made = 3
    local lines = Q.Restock({ c }, e)
    eq(lines[1].qty, 4, "10 wanted, 3 a cast: 4 casts, not 10")
    local rows, tot = Q.Profit({ { itemId = 1, qty = 4, made = 3 } }, e, function() return "sell" end)
    eq(rows[1].net, 12 * (10000 - 500 - 5000), "4 casts make 12")
    eq(tot.net, rows[1].net)
end

function T.test_min_profit_skip()
    local Q = (Mock.reset() or Mock.load("Queue")).Queue
    -- sell 10000: after the 5% cut 9500, minus 300 deposit, minus 9000 cost = 200 profit each
    local e = env({ values = { min = 500, sell = 10000 }, cost = { [1] = 9000, [2] = 9000 }, dep = { [1] = 300 } })
    local lines, skipped = Q.Restock({ cand(1), cand(2, { minProfit = "low", sell = "sell", restock = 1, maxCraft = 0 }) }, e)
    eq(#lines, 0)
    eq(#skipped, 2)
    assert(skipped[1].why:find("under your min"), skipped[1].why)
    assert(skipped[2].why:find("no value"), "a min profit with no value skips: " .. skipped[2].why)
    local e2 = env({ values = { min = 500 }, cost = { [1] = 9000 } })
    local _, s2 = Q.Restock({ cand(1) }, e2)
    assert(s2[1].why:find("no sell price"), s2[1].why)
end

function T.test_profit_after_cut_and_deposit()
    local Q = (Mock.reset() or Mock.load("Queue")).Queue
    local e = env({ values = { sell = 10000 }, cost = { [1] = 6000, [2] = 1000 }, dep = { [1] = 100 } })
    local m = Q.Money(1, 3, "sell", e)
    eq(m.sell, 30000); eq(m.cost, 18000); eq(m.cut, 1500); eq(m.deposit, 300)
    eq(m.profit, 12000, "before cut and deposit"); eq(m.net, 10200, "after cut and deposit")
    local rows, total = Q.Profit({ { itemId = 1, qty = 3 }, { itemId = 2, qty = 1 }, { itemId = 9, qty = 1 } }, e, function() return "sell" end)
    eq(rows[1].net, 10200); eq(rows[2].net, 10000 - 500 - 1000)
    eq(rows[3].net, nil, "no cost: no profit shown")
    eq(total.net, 10200 + 8500); eq(total.unpriced, 1)
end

function T.test_mats_minus_have()
    Mock.reset()
    _G.TorporSimCharDB = { queue = { items = { { spellId = 10, itemId = 1, name = "Elixir", qty = 3, restock = true,
        reagents = { { id = 50, need = 2 }, { id = 60, need = 1 } } } } } }
    local ns = Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", "Shop", "Queue")
    local G = ns.Groups
    G.Create("Mats"); G.Add("Mats", 50)
    assert(G.SaveOp("shop", "Mats buy", { max = "75c" })); G.SetOp("Mats", "shop", "Mats buy")
    ns.Queue.SyncShop()
    local lines = ns.Shop.Lines()
    local by = {}
    for _, l in ipairs(lines) do by[l.id] = l end
    eq(by[50].need, 6); eq(by[50].src, "queue"); eq(by[50].max, 75, "the mat group's shop max")
    eq(by[60].max, nil, "no group: Shop's own 110% rule")
    local rows = ns.Shop.Rows(lines, function(id) return id == 50 and 4 or 0 end, function() return nil end, {})
    for _, r in ipairs(rows) do if r.line.id == 50 then eq(r.toBuy, 2, "need minus have"); eq(r.maxEach, 75) end end
end

-- the live path: grouped items with a craft operation, the recipe the character knows, old restock lines replaced
function T.test_queue_restock_live()
    Mock.reset()
    _G.TorporSimCharDB = { professions = { Alchemy = { recipes = { { spellId = 10, itemId = 1, name = "Elixir" } } } },
        queue = { items = { { spellId = 10, itemId = 1, name = "Elixir", qty = 9, restock = true }, { spellId = 77, name = "Hand", qty = 1 } } } }
    _G.C_Item = { GetItemCount = function(id) return id == 1 and 3 or 0 end }
    local ns = Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", "Shop", "Queue")
    local G, Q = ns.Groups, ns.Queue
    G.Create("Potions"); G.Add("Potions", 1); G.Add("Potions", 2)
    assert(G.SaveOp("craft", "Keep 5", { restock = 5, minProfit = "1c", sell = "50s" })); G.SetOp("Potions", "craft", "Keep 5")
    ns.PriceString.SOURCES.craftcost = function() return 1 end -- no Ledger here: the craft cost is test_profit_after_cut_and_deposit's
    local r = Q.QueueRestock("Potions")
    eq(r.added, 1); eq(#r.skipped, 1); eq(r.skipped[1].id, 2); assert(r.skipped[1].why:find("no recipe"), r.skipped[1].why)
    local items = Q.Items()
    eq(#items, 2, "the old restock line is replaced, the hand-added one stays")
    local msg, why = G.RestockText(r) -- the Groups page's message after Queue restock, and the why on each item row
    assert(msg:find("Queued 1", 1, true) and msg:find("skipped 1", 1, true), msg)
    assert(why[1]:find("queued x2: profit", 1, true) and why[1]:find("have 3 of 5", 1, true), why[1])
    assert(why[2]:find("skipped: no recipe", 1, true), why[2])
    eq(items[1].name, "Hand"); eq(items[2].qty, 2, "5 minus 3 in the bags"); assert(items[2].why:find("have 3 of 5"), items[2].why)
    -- John: preview reads, queue_restock acts
    local TL = ns.Tools
    assert(TL.reg["craft.restock_preview"] and TL.reg["craft.restock_preview"].kind == "read")
    assert(TL.reg["craft.queue_restock"] and TL.reg["craft.queue_restock"].kind == "action")
    assert(TL.reg["craft.queue_profit"] and TL.reg["craft.queue_profit"].kind == "read")
    local p = TL.reg["craft.restock_preview"].run({ path = "Potions" })
    eq(p.lines[1].qty, 2); eq(#Q.Items(), 2, "preview changes nothing")
end

function T.test_add_never_merges_into_restock_line()
    Mock.reset()
    _G.TorporSimCharDB = { queue = { items = { { spellId = 10, itemId = 1, name = "Elixir", qty = 2, restock = true } } } }
    local Q = Mock.load("Queue").Queue
    local envW = { recipe = function(s) return s == 10 and { spellId = 10, itemId = 1, name = "Elixir", made = 1, reagents = {} } or nil end }
    Q.Add(10, 3, envW)
    eq(#Q.Items(), 2, "a hand add stays its own line (the next restock replaces only its own)")
end

function T.test_restock_keeps_other_groups_lines()
    Mock.reset()
    _G.TorporSimCharDB = { queue = { items = { { spellId = 30, itemId = 3, name = "Flask", qty = 4, restock = true } } } }
    local ns = Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", "Shop", "Queue")
    ns.Groups.Create("Potions"); ns.Groups.Create("Flasks"); ns.Groups.Add("Flasks", 3)
    ns.Queue.QueueRestock("Potions")
    eq(#ns.Queue.Items(), 1, "restocking Potions leaves the Flasks restock line")
    ns.Queue.QueueRestock("Flasks")
    eq(#ns.Queue.Items(), 0, "restocking Flasks (no recipe known now) takes its old line out")
end

return T
