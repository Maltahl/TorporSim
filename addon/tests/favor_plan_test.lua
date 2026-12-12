-- F150: writ/crate plan after the price list: plan, left to buy, plan buyer (arming), route, pouch, rank, hand-in rules. Pure functions.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...) Mock.reset(); _G.TorporSimDB, _G.TorporSimCharDB = {}, {}; return Mock.load(...) end
local function ids(orders) local t = {}; for i, o in ipairs(orders) do t[i] = o.id end return table.concat(t, ",") end

function T.test_plan_carried_first()
    local F = load("Favor").Favor
    local ws = { { id = 1, rep = 100, cost = 100 }, { id = 2, rep = 100, cost = 900 } }
    local p = F.PlanOrders(ws, 0, { carried = { [2] = true } })
    eq(ids(p.orders), "2", "carried at amount 0")
    p = F.PlanOrders(ws, 100, { carried = { [2] = true } })
    eq(ids(p.orders), "2", "the carried one already reaches the goal")
    p = F.PlanOrders(ws, 150, { carried = { [2] = true } })
    eq(ids(p.orders), "2,1")
end

function T.test_plan_one_per_writ_per_day()
    local F = load("Favor").Favor
    local ws = { { id = 1, rep = 100, cost = 100, npc = 7 }, { id = 2, rep = 100, cost = 200, npc = 7 }, { id = 3, rep = 100 } }
    local p = F.PlanOrders(ws, 1000, { done = { [1] = true } })
    eq(ids(p.orders), "2", "done today out, its customer's other writ stays, unpriced counted apart")
    eq(p.unpriced, 1); eq(p.short, true)
    eq(ids(F.PlanOrders(ws, 1000, { skip = { [2] = true } }).orders), "1", "left-out writ")
    eq(ids(F.PlanOrders(ws, 0, { skip = { [2] = true }, carried = { [2] = true } }).orders), "2", "left out but carried: still planned")
end

function T.test_plan_crate_repeat_cap_40()
    local F = load("Favor").Favor
    local p = F.PlanCrates({ { id = 9, favor = 10, cost = 5 } }, 1e6)
    eq(#p.orders, 40); eq(p.short, true); eq(p.cost, 200)
    eq(#F.PlanCrates({ { id = 9, favor = 10, cost = 5 } }, 35).orders, 4)
end

function T.test_fastest_same_zone_within_1_5x()
    local F = load("Favor").Favor
    local function plan(bz)
        local ws = { { id = 1, rep = 100, cost = 100, zone = 1 }, { id = 2, rep = 100, cost = bz, zone = 1 }, { id = 3, rep = 100, cost = 120, zone = 2 } }
        return ids(F.PlanOrders(ws, 200, { fastest = true }).orders)
    end
    eq(plan(140), "1,2", "1.4x in a visited zone is taken over a cheaper writ elsewhere")
    eq(plan(160), "1,3", "1.6x is not")
end

function T.test_left_to_buy_mailbox_counts()
    local F = load("Favor").Favor
    local st = {}
    eq(F.LeftToBuy(5, 0, 0, st), 5)
    eq(F.LeftToBuy(5, 0, 5, st), 0, "bought and sitting in the mailbox")
    eq(F.LeftToBuy(5, 0, 0, st), 0, "mail taken and the goods spent into a crate: not back on the list")
    eq(F.LeftToBuy(5, 2, 0, {}), 3)
    eq(F.PriceTone(100, 100), "ok"); eq(F.PriceTone(109, 100), "near"); eq(F.PriceTone(111, 100), "over")
end

function T.test_shopper_retry_3_then_unchecked()
    local F = load("Favor").Favor
    local s = F.ShopCheck()
    eq(s.status, "checking")
    F.ShopCheck(s, false); eq(s.status, "checking"); F.ShopCheck(s, false); eq(s.status, "checking")
    F.ShopCheck(s, false); eq(s.status, "unchecked", "never none listed")
    local t = F.ShopCheck(); F.ShopCheck(t, true, 0); eq(t.status, "none")
    local u = F.ShopCheck(); F.ShopCheck(u, true, 3); eq(u.status, "listed")
end

function T.test_shopper_step_20pct()
    local F = load("Favor").Favor
    local r = F.ShopPick({ { price = 100, qty = 2 }, { price = 125, qty = 5 }, { price = 119, qty = 5 } }, 6, "commodity")
    eq(#r.buy, 2); eq(r.buy[1].price, 100); eq(r.buy[2].price, 119); eq(r.n, 6, "capped at what is needed")
    eq(r.buy[2].n, 4)
    local a = F.ShopPick({ { price = 50, qty = 10 }, { price = 60, qty = 1 }, { price = 70, qty = 1 } }, 2, "auction")
    eq(a.buy[1].price, 60, "an auction: the lowest one that does not exceed what is needed"); eq(a.note, nil)
    eq(F.ShopPick({ { price = 50, qty = 10 } }, 2, "auction").note, "bigger stacks", "every listing a bigger stack: noted, still listed")
end

function T.test_shopper_arms_on_50pct_over_scan()
    local F = load("Favor").Favor
    eq(F.NeedsArm({ price = 151, scan = 100 }), true)
    eq(F.NeedsArm({ price = 150, scan = 100 }), false)
    eq(F.NeedsArm({ price = 100, scan = 100, first = 80, step = 10 }), true, "over the first price seen by more than the step")
    eq(F.NeedsArm({ price = 100, scan = 100, listing = 90, quote = 95 }), true, "quote dearer than the listing")
    local st = {}
    eq(F.ArmClick(st, 10, true), "armed")
    eq(F.ArmClick(st, 10.5, true), "wait")
    eq(F.ArmClick(st, 11.1, true), "buy")
    eq(F.ArmClick({}, 1, false), "buy")
end

function T.test_held_goods_wait_for_writ()
    local F = load("Favor").Favor
    local orders = { { id = 1, buy = { [50] = 2 } }, { id = 2, buy = { [50] = 1 } } }
    local l = F.BuyList(orders, { [1] = "none", [2] = "listed", [50] = "listed" })
    eq(l[1].item, 2, "writ 2 listed and its goods listed"); eq(#l, 2); eq(l[2].item, 50); eq(l[2].n, 1, "goods held for the waiting writ's share only")
    eq(#F.BuyList({ { id = 1, buy = { [50] = 2 } } }, { [1] = "listed", [50] = "checking" }), 0, "the writ waits for its goods, and the goods for the writ's goods check")
    eq(#F.BuyList({ { id = 1, buy = { [50] = 2 } } }, { [1] = "listed", [50] = "none" }), 0, "either alone hands nothing in")
    eq(#F.BuyList({ { id = 1, buy = { [50] = 2 } } }, { [1] = "listed", [50] = "listed" }), 2)
end

local function len(stops, from)
    local d, x, y = 0, from.x, from.y
    for _, s in ipairs(stops) do d = d + math.sqrt((s.x - x) ^ 2 + (s.y - y) ^ 2); x, y = s.x, s.y end
    return d
end
function T.test_route_nearest_then_2opt()
    local F = load("Favor").Favor
    local from = { x = 0, y = 0, c = 1 }
    local stops = { { id = "a", x = 10, y = 0, c = 1 }, { id = "b", x = 30, y = 10, c = 1 }, { id = "c", x = 30, y = 0, c = 1 }, { id = "d", x = 10, y = 10, c = 1 } }
    local r = F.Route(stops, from)
    eq(#r, 4)
    local best = math.huge
    local function perm(a, k) if k == 0 then best = math.min(best, len(a, from)) return end for i = 1, k do a[i], a[k] = a[k], a[i]; perm(a, k - 1); a[i], a[k] = a[k], a[i] end end
    perm({ stops[1], stops[2], stops[3], stops[4] }, 4)
    assert(len(r, from) <= best + 1e-9, "uncrossed: " .. len(r, from) .. " vs " .. best)
end

function T.test_route_other_continent_last()
    local F = load("Favor").Favor
    local r = F.Route({ { id = "b1", x = 1, y = 0, c = 2 }, { id = "a1", x = 500, y = 0, c = 1 }, { id = "b2", x = 2, y = 0, c = 2 }, { id = "a2", x = 900, y = 0, c = 1 } }, { x = 0, y = 0, c = 1 })
    eq(ids(r), "a1,a2,b1,b2")
end

function T.test_route_reroutes_only_own()
    local F = load("Favor").Favor
    local route = { id = "plan", stops = { { id = "a", x = 5, y = 0, c = 1 }, { id = "b", x = 9, y = 0, c = 1 } } }
    local out = F.RerouteAfter(route, "plan", "a", { x = 5, y = 0, c = 1 })
    eq(ids(out.stops), "b")
    local foreign = F.RerouteAfter(route, "someone else", "a", { x = 5, y = 0, c = 1 })
    eq(#foreign.stops, 2, "a foreign route is left alone")
    local near = F.NearFlights({ x = 0, y = 0, c = 1 }, { { n = "A", x = 100, y = 0, c = 1 }, { n = "B", x = 600, y = 0, c = 1 }, { n = "C", x = 50, y = 0, c = 1, known = true } }, true)
    eq(#near, 1); eq(near[1].n, "A")
    eq(#F.NearFlights({ x = 0, y = 0, c = 1 }, { { n = "A", x = 100, y = 0, c = 1 } }, false), 0, "none until any flight point is known")
end

function T.test_pouch_first_gain_5s()
    local F = load("Favor").Favor
    local st = {}
    F.PouchOpen(st, 777, 100)
    eq(F.PouchMoney(st, 101, -10000), nil, "gold lost is not the pay")
    eq(F.PouchMoney(st, 102, 30000), 30000)
    eq(F.PouchMoney(st, 103, 5), nil, "only the first gain")
    local avg = {}
    F.PouchAvg(avg, 777, 30000); F.PouchAvg(avg, 777, 10000)
    eq(avg[777].n, 2); eq(avg[777].sum, 40000)
    local st2 = {}
    F.PouchOpen(st2, 777, 100)
    eq(F.PouchMoney(st2, 106, 30000), nil, "later than 5 s")
end

function T.test_rank_after_crosses_threshold()
    local F = load("Favor").Favor
    eq(F.RankAfter(2900, 0), "Neutral")
    eq(F.RankAfter(2900, 200), "Friendly")
    eq(F.RankAfter(8900, 200), "Honored")
    eq(F.RankAfter(41000, 5000), "Exalted")
end

function T.test_handin_only_listed_quests()
    local F = load("Favor").Favor
    eq(F.HandInOK(100, { [100] = "writ" }, false), true)
    eq(F.HandInOK(200, { [100] = "writ" }, false), false, "another quest on the same NPC")
end

function T.test_handin_no_reward_choice_only()
    local F = load("Favor").Favor
    eq(F.HandInOK(5, { [5] = "crate" }, true), false)
    eq(F.HandInOK(5, { [5] = "crate" }, false), true)
    eq(F.HandInOK(5, { [5] = "crate" }, false, true), false, "in combat never")
end

function T.test_open_next_combat_deferred()
    local F = load("Favor").Favor
    local q, n = {}, 0
    F.Defer(q, true, function() n = n + 1 end)
    eq(n, 0); eq(#q, 1)
    F.Defer(q, false, function() n = n + 10 end)
    eq(n, 10, "out of combat it runs at once")
    F.Flush(q); eq(n, 11); eq(#q, 0)
end

function T.test_carried_strip_needs_and_rank()
    local F = load("Favor").Favor
    local ws = { { id = 1, ask = 50, askN = "Bar", rep = 100 }, { id = 2, ask = 51, rep = 200 }, { id = 3, ask = 52, rep = 999 } }
    local s = F.Strip(ws, { [1] = true, [2] = true }, { [50] = { bags = 1, bank = 0, mail = 0 }, [51] = { bags = 0, bank = 1, mail = 0 } }, 8900)
    eq(#s.rows, 2); eq(s.rows[1].where, "bags"); eq(s.rows[2].where, "bank"); eq(s.rep, 300); eq(s.rank, "Honored")
    eq(F.Strip(ws, { [1] = true }, {}, 0).rows[1].where, "missing")
end

function T.test_john_tools_registered_and_safe()
    local ns = load("Favor", "Tools")
    local TL = ns.Tools
    for _, n in ipairs({ "favor.plan", "favor.left", "favor.route_show" }) do assert(TL.reg[n], n .. " registered") end
    eq(TL.reg["favor.plan"].kind, "read"); eq(TL.reg["favor.route_show"].kind, "action")
    local r = TL.Call("favor.plan", { rep = 500 })
    eq(r.ok, true, tostring(r.err)); eq(r.r.n, 0, "no data: an empty plan, not an error"); eq(r.r.short, true)
    eq(TL.Call("favor.plan", { rep = -1 }).ok, false)
    eq(TL.Call("favor.left", {}).ok, true)
    local sv = TL.Call("favor.plan", { rep = 100 }).r
    assert(sv.rank == nil and sv.gold == nil, "no personal standing or gold in what John reads")
end

function T.test_plan_state_runs_log_and_hand_in()
    local F = load("Favor").Favor
    F.StartPlan("writ", { { id = 1, q = 11, rep = 100, cost = 50 }, { id = 2, q = 12, rep = 100, cost = 70 } }, 1000)
    local c = _G.TorporSimCharDB.favor
    eq(#c.plan.orders, 2)
    F.PlanTurnIn(11, 2000)
    eq(c.plan.orders[1].done, true); eq(c.plan.spent, 50)
    F.StartPlan("writ", { { id = 3, q = 13, rep = 10, cost = 1 } }, 3000)
    eq(#c.runs, 1, "a new plan ends the old one and logs it"); eq(c.runs[1].orders, 1); eq(c.runs[1].spent, 50)
    for i = 1, 25 do F.StartPlan("writ", { { id = 3, q = 13, rep = 10, cost = 1 } }, 3000 + i) end
    eq(#c.runs, 20, "the last 20 runs")
end

function T.test_route_two_zones_zone_by_zone_and_from_unknown()
    local F = load("Favor").Favor
    -- zone-local coordinates: a Z2 stop at 11,10 is not near a Z1 stop at 10,10
    local stops = { { id = "a", x = 10, y = 10, c = "Z1" }, { id = "b", x = 11, y = 10, c = "Z2" }, { id = "c", x = 50, y = 10, c = "Z1" }, { id = "d", x = 12, y = 10, c = "Z2" } }
    eq(ids(F.Route(stops, { x = 0, y = 10, c = "Z1" })), "a,c,b,d", "finish Z1 before Z2")
    local r = F.Route(stops, nil)
    eq(#r, 4, "unknown start: no arbitrary start point")
    local sw = 0
    for i = 2, 4 do if r[i].c ~= r[i - 1].c then sw = sw + 1 end end
    eq(sw, 1, "zone by zone")
    F.StartPlan("writ", { { id = 1, q = 1, cost = 1, npc = { zone = "Z1", x = 1, y = 1, n = "A" } }, { id = 2, q = 2, cost = 1, npc = { zone = "Z2", x = 1, y = 1, n = "B" } }, { id = 3, q = 3, cost = 1, npc = { zone = "Z1", x = 2, y = 1, n = "C" } } }, 1)
    eq(F.PlanRoute()[3].zone, "Z2" == F.PlanRoute()[3].zone and "Z2" or "?", "Z2 stop is not mixed into Z1")
    local pr = F.PlanRoute()
    eq(pr[1].zone, pr[2].zone, "the two Z1 stops are together")
end

function T.test_arm_two_consecutive_buys()
    local F = load("Favor").Favor
    local st = {}
    eq(F.ArmClick(st, 1, true), "armed"); eq(F.ArmClick(st, 2.5, true), "buy")
    eq(F.ArmClick(st, 3, true), "armed", "the next armed buy needs its own first click")
    eq(F.ArmClick(st, 3.2, true), "wait"); eq(F.ArmClick(st, 4.5, true), "buy")
    F.ArmClick(st, 5, true); eq(F.ArmClick(st, 5.1, false), "buy"); eq(st.armedAt, nil, "an unarmed buy clears it")
end

function T.test_review1_nits()
    local F = load("Favor").Favor
    local p = F.PlanOrders({ { id = 1, rep = 10 } }, 0, { carried = { [1] = true } })
    eq(#p.orders, 1); eq(p.unpriced, 1, "a carried writ without a price counts as unpriced")
    _G.TorporSimCharDB.favor = { plan = {} }
    eq(F.PlanTurnIn(1, 1), nil); eq(F.LeftNow().items, 0)
    F.StartPlan("writ", { { id = 1, q = 1, cost = 1 } }, 1)
    F.LeftNow(); eq(next(_G.TorporSimCharDB.favor.plan.bought), nil, "a read does not write the plan")
    F.LeftNow(true); assert(next(_G.TorporSimCharDB.favor.plan.bought), "the page keeps the held max")
end

return T
