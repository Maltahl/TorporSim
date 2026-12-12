-- 4.20 crafting wave (F059, F155, F172, F285, F286): pure parts of Queue.lua (queue from the game, prerequisites, shopping demand,
-- bag room, blocked reason, batch time, vendor strip, auto-buy), Crafts.lua (sticky route, cooldown recipes, training must pay),
-- Craft.lua (skill-up chance and next step cost), Disenchant.lua (guaranteed, level up, chunked job, never list, buy to the list)
-- and Overlay.lua (recipe already known / guild needs it). Clean-room specs naowh-craft-queue, naowh-skillup-plan,
-- naowh-disenchant-deals, naowh-market-small (S15).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load(...) Mock.reset(); _G.TorporSimCharDB = nil; return Mock.load(...) end

---------------------------------------------------------------- F285: queue from the game
-- recipes: 100 Bronze Bar (2 copper + 2 tin -> 2 bars), 200 Gauntlets (4 bars + 1 leather), 300 Transmute (cooldown), loop 400 <-> 401
local R = {
    [100] = { spellId = 100, itemId = 2841, name = "Bronze Bar", made = 2, reagents = { { id = 2840, need = 2 }, { id = 3576, need = 2 } } },
    [200] = { spellId = 200, itemId = 7000, name = "Gauntlets", made = 1, reagents = { { id = 2841, need = 4 }, { id = 2318, need = 1 } } },
    [300] = { spellId = 300, itemId = 12360, name = "Transmute: Arcanite", made = 1, cd = true, reagents = { { id = 12359, need = 1 } } },
    [310] = { spellId = 310, itemId = 7001, name = "Arcanite Thing", made = 1, reagents = { { id = 12360, need = 1 } } },
    [400] = { spellId = 400, itemId = 9001, name = "Loop A", made = 1, reagents = { { id = 9002, need = 1 } } },
    [401] = { spellId = 401, itemId = 9002, name = "Loop B", made = 1, reagents = { { id = 9001, need = 1 } } },
    [410] = { spellId = 410, itemId = 9010, name = "Uses Loop", made = 1, reagents = { { id = 9001, need = 1 } } },
}
local MAKER = {}
for _, r in pairs(R) do MAKER[r.itemId] = r end
local function env(price, have)
    return { recipe = function(s) return R[s] end, maker = function(id) return MAKER[id] end,
        price = function(id) return price[id] end, have = function(id) return (have or {})[id] or 0 end }
end

function T.test_add_queues_cheaper_prereq()
    local Q = load("Queue").Queue
    -- a bar costs 2 x 10 + 2 x 10 = 40 per craft for 2 bars = 20 each; buying one is 50: smelt them
    local lines = Q.Plan(200, 1, env({ [2840] = 10, [3576] = 10, [2841] = 50, [2318] = 5 }))
    eq(#lines, 2, "smelt + craft"); eq(lines[1].spellId, 100); eq(lines[1].pre, true); eq(lines[1].qty, 2, "4 bars at 2 a craft")
    eq(lines[2].spellId, 200); eq(lines[2].qty, 1)
    -- dearer to smelt than to buy: no prerequisite
    eq(#Q.Plan(200, 1, env({ [2840] = 100, [3576] = 100, [2841] = 50, [2318] = 5 })), 1, "buy the bars")
    -- bars in the bags: only the shortfall is smelted
    local l2 = Q.Plan(200, 1, env({ [2840] = 10, [3576] = 10, [2841] = 50 }, { [2841] = 3 }))
    eq(l2[1].qty, 1, "one bar short, one smelt")
    -- Add merges into the stored queue, prerequisites first
    local n = Q.Add(200, 1, env({ [2840] = 10, [3576] = 10, [2841] = 50, [2318] = 5 }))
    eq(n, 2); eq(Q.Items()[1].spellId, 100); eq(Q.Items()[2].spellId, 200)
    Q.Add(200, 1, env({ [2840] = 10, [3576] = 10, [2841] = 50, [2318] = 5 }))
    eq(#Q.Items(), 2, "same recipe merges"); eq(Q.Items()[2].qty, 2)
end

function T.test_no_prereq_from_cooldown_recipe_or_cycle()
    local Q = load("Queue").Queue
    eq(#Q.Plan(310, 1, env({ [12359] = 1, [12360] = 1000 })), 1, "never a transmute in a plan")
    local l = Q.Plan(410, 1, env({ [9001] = 1000, [9002] = 1 }))
    -- Loop A from Loop B is cheaper, but Loop B is made of Loop A: the cycle is bought, the plan terminates
    assert(#l <= 2, "cycle bounded")
    for _, x in ipairs(l) do assert(x.spellId ~= 401, "the part that loops back is bought") end
end

function T.test_demand_shrinks_after_craft()
    local Q = load("Queue").Queue
    local items = { { spellId = 100, qty = 2, pre = true }, { spellId = 200, qty = 1 } }
    local d = Q.Demand(items, function(s) return R[s] end)
    eq(d[2840], 4); eq(d[3576], 4); eq(d[2318], 1); eq(d[2841], nil, "bars the queue makes are not bought")
    items[1].qty = 1 -- one smelt done
    eq(Q.Demand(items, function(s) return R[s] end)[2840], 2, "less ore after a smelt")
    eq(next(Q.Demand({}, function(s) return R[s] end)), nil, "an empty queue wants nothing")
end

function T.test_bag_room_caps_batch()
    local Q = load("Queue").Queue
    -- 2 free slots, an output that does not stack, reagents that empty no slot: 2 casts
    eq(Q.BagRoom(10, { free = 2, stack = 1, made = 1 }), 2)
    -- stacks of 20 with 5 room on a partial stack, 2 made a cast: 5 room + 1 free slot x 20 = 25 -> 12 casts
    eq(Q.BagRoom(30, { free = 1, room = 5, stack = 20, made = 2 }), 12)
    -- reagents from the smallest stack first: the 1-stack empties after one cast and frees its slot
    eq(Q.BagRoom(5, { free = 0, stack = 1, made = 1, mats = { { need = 1, stacks = { 1, 1, 1, 1, 1 } } } }), 5, "freed slots take the output")
    eq(Q.BagRoom(5, { free = 9, stack = 1, made = 1, mats = { { need = 2, stacks = { 5 } } } }), 2, "no more than the reagents make")
    eq(Q.BagRoom(5, { free = 0, stack = 1, made = 1 }), 0, "no room: nothing starts")
    eq(Q.BagRoom(500, { free = 999, stack = 1, made = 1 }), 200, "simulation capped at 200")
end

-- review r1: a recipe that makes no item (an enchant) never needs bag room; full bags must not cap or block it
function T.test_bag_room_ignores_recipes_without_an_output_item()
    local Q = load("Queue").Queue
    _G.C_Container = { GetContainerNumFreeSlots = function() return 0, 0 end }
    eq(Q.BagRoom(10, Q.RoomOf({ line = { spellId = 7418, qty = 10 }, made = 1 })), 10, "enchant: no output, no cap")
    -- an item the line lacks but the open window knows is still capped
    eq(Q.BagRoom(10, Q.RoomOf({ line = { spellId = 100, qty = 10 }, itemId = 2841, made = 1 })), 0, "window's output item: bags full")
    _G.C_Container = nil
end

function T.test_blocked_names_forge_and_batch_time()
    local Q = load("Queue").Queue
    eq(Q.Blocked({ { name = "Anvil", met = true }, { name = "Forge", met = false } }), "Forge")
    eq(Q.Blocked({ { name = "Anvil", met = true } }), nil)
    eq(Q.Blocked(nil), nil)
    eq(Q.BatchSeconds(4, 0), 12, "0 cast time before the first cast: 3 s each")
    eq(Q.BatchSeconds(4, 2.5), 10)
end

function T.test_craft_next_waits_for_profession()
    local Q = load("Queue").Queue
    _G.TorporSimCharDB = { queue = { items = { { spellId = 100, name = "Bronze Bar", qty = 1 } } }, professions = { Mining = { recipes = { { spellId = 100 } } } } }
    _G.GetNumTradeSkills = nil; _G.C_TradeSkillUI = nil
    local crafted = false
    _G.DoTradeSkill = function() crafted = true end
    eq(Q.CraftNext(), false); eq(crafted, false, "no protected call with the profession closed")
    eq(Q.Waiting(), "Mining", "the line says which profession to open")
end

---------------------------------------------------------------- F172: vendor strip
function T.test_vendor_buys_round_up_cap_and_skip_ext_cost()
    local Q = load("Queue").Queue
    local merchant = { { index = 1, id = 2320, price = 10, stack = 1, avail = -1 }, { index = 2, id = 2678, price = 20, stack = 5, avail = -1 },
        { index = 3, id = 3371, price = 5, stack = 1, avail = 2 }, { index = 4, id = 9999, price = 0, stack = 1, avail = -1, ext = true } }
    local b = Q.VendorBuys(merchant, { [2320] = 3, [2678] = 7, [3371] = 5, [9999] = 1, [1234] = 2 })
    eq(#b, 3, "no extended cost, nothing the merchant lacks")
    eq(b[1].id, 2320); eq(b[1].purchases, 3); eq(b[1].cost, 30)
    eq(b[2].id, 2678); eq(b[2].purchases, 2, "7 in stacks of 5: 2 purchases"); eq(b[2].qty, 10); eq(b[2].cost, 40)
    eq(b[3].purchases, 2, "limited stock caps the buy")
end

function T.test_auto_buy_once_per_visit_shift_skips_150g_cap()
    local Q = load("Queue").Queue
    local buys = { { index = 1, id = 2320, purchases = 3, qty = 3, cost = 30 } }
    local v = {}
    eq(Q.AutoBuy(v, buys, { on = false }), nil, "opt-in")
    eq(Q.AutoBuy(v, buys, { on = true, shift = true }), nil, "Shift at open skips"); eq(v.spent, true)
    v = {}
    eq(#Q.AutoBuy(v, buys, { on = true }), 1); eq(Q.AutoBuy(v, buys, { on = true }), nil, "once per visit")
    v = {}
    local r, why = Q.AutoBuy(v, { { index = 1, id = 1, purchases = 1, qty = 1, cost = 1500000 } }, { on = true })
    eq(r, nil); eq(why, "cap", "150 g and over is left to Buy all")
    eq(Q.AutoBuy({}, buys, { on = true, combat = true }), nil, "never in combat")
end

---------------------------------------------------------------- F155: skill-up chance, next step cost, sticky route, training must pay
function T.test_chance_live_colour_wins_and_next_step_cost()
    local C = load("Crafts", "Craft").Craft
    local rec = { req = 50, y = 60, g = 70, gr = 80 }
    eq(C.ChanceOf({ diff = "optimal" }, 75, rec), 1, "orange in the game is 100% whatever the data says")
    eq(C.ChanceOf({ diff = "trivial" }, 55, rec), 0, "grey in the game is 0%")
    eq(C.ChanceOf({ diff = "medium" }, 70, rec), 0.5, "yellow/green: the data line (80-70)/(80-60)")
    eq(C.ChanceOf({ diff = "easy" }, 70, nil), 0.25, "no data: the colour's table value")
    local rows = { { name = "A", diff = "optimal", cost = 100 }, { name = "B", diff = "medium", cost = 40 }, { name = "C", diff = "trivial", cost = 1 } }
    local n = C.NextStep(rows, 70, function(r) return r.name == "B" and rec or nil end)
    eq(n.name, "B", "40 / 0.5 = 80 per point beats 100"); eq(n.per, 80); eq(n.chance, 0.5); eq(n.colour, "medium")
    eq(C.NextStep({ { name = "G", diff = "trivial", cost = 1 } }, 70), nil, "nothing gives a point")
end

local function stickyRecs(bCost)
    local a = { s = 1, n = "A", src = "start", req = 1, y = 100, g = 110, gr = 120, r = {} }
    local b = { s = 2, n = "B", src = "start", req = 10, y = 100, g = 110, gr = 120, r = {} }
    return { { rec = a, learned = true }, { rec = b, learned = true } }, function(rec) return rec.n == "A" and 100 or bCost end
end
function T.test_sticky_10pct()
    local CB = load("Crafts").Crafts
    local recs, cost = stickyRecs(95)
    local r = CB.Route(recs, { from = 1, to = 20, cap = 75, cost = cost })
    eq(#r.steps, 1, "B is only 5% cheaper: A stays"); eq(r.steps[1].rec.n, "A")
    recs, cost = stickyRecs(89)
    r = CB.Route(recs, { from = 1, to = 20, cap = 75, cost = cost })
    eq(#r.steps, 2, "B 11% cheaper: switch"); eq(r.steps[2].rec.n, "B"); eq(r.steps[2].from, 10)
end

function T.test_cooldown_recipe_never_planned()
    local CB = load("Crafts").Crafts
    local t = { s = 1, n = "Transmute: Arcanite", src = "start", req = 1, y = 100, g = 110, gr = 120, r = {} }
    local m = { s = 2, n = "Mooncloth", src = "start", req = 1, y = 100, g = 110, gr = 120, r = {} }
    local p = { s = 3, n = "Plain", src = "start", req = 1, y = 100, g = 110, gr = 120, r = {} }
    assert(CB.Cooldown(t) and CB.Cooldown(m) and not CB.Cooldown(p))
    local r = CB.Route({ { rec = t, learned = true }, { rec = m, learned = true }, { rec = p, learned = true } },
        { from = 1, to = 5, cap = 75, cost = function(rec) return rec.n == "Plain" and 100 or 1 end })
    eq(r.steps[1].rec.n, "Plain")
end

function T.test_training_must_pay()
    local CB = load("Crafts").Crafts
    local a = { s = 1, n = "Known", src = "start", req = 1, y = 100, g = 110, gr = 120, r = {} }
    local b = { s = 2, n = "Trainable", src = "trainer", fee = 500, req = 1, y = 100, g = 110, gr = 120, r = {} }
    local recs = { { rec = a, learned = true }, { rec = b } }
    -- 10 points: Known 100 each (1000), Trainable 80 each + 500 to learn (1300): training does not pay
    local o = { from = 1, to = 11, cap = 75, cost = function(rec) return rec.n == "Known" and 100 or 80 end, learnCost = function(rec) return rec.fee end }
    eq(CB.Route(recs, o).steps[1].rec.n, "Trainable", "the plain route takes it")
    local r = CB.RoutePaid(recs, o)
    eq(r.steps[1].rec.n, "Known"); eq(r.train, 0, "no training step for it"); eq(r.reach, 11)
    -- 100 points: 80 x 100 + 500 = 8500 beats 10000: kept
    o.to = 101
    eq(CB.RoutePaid(recs, o).steps[1].rec.n, "Trainable")
end

---------------------------------------------------------------- F286: disenchant deals 2
local function dprice(id) return ({ [10940] = 100, [10938] = 1000, [10939] = 1000, [10978] = 3000 })[id] end
function T.test_guaranteed_only_when_min_outcome_beats_buy()
    local D = load("Crafts", "Disenchant").Disenchant
    local parts = D.Breaks(18, 2, 4) -- 75% 2-3 dust, 20% 1-2 essence, 5% shard
    eq(D.MinValue(parts, dprice), 200, "the least: 2 dust")
    local items = { { id = 1, buy = 150, info = { ilvl = 18, quality = 2, class = 4 } }, { id = 2, buy = 250, info = { ilvl = 18, quality = 2, class = 4 } } }
    local rows = D.Deals(items, { price = dprice })
    local by = {}
    for _, r in ipairs(rows) do by[r.id] = r end
    eq(by[1].sure, true); eq(by[2].sure, false)
    eq(#D.Deals(items, { price = dprice, sure = true }), 1, "the guaranteed filter")
    eq(#D.Deals(items, { price = function(id) return id == 10940 and 100 or nil end }), 0, "an unpriced material: no deal")
end

function T.test_level_up_top10_low_outlay_none_at_60()
    local D = load("Crafts", "Disenchant").Disenchant
    local items = {}
    for i = 1, 14 do items[i] = { id = i, buy = i * 100, info = { ilvl = 12, quality = 2, class = 4 } } end
    local rows = D.LevelUp(items, 25, dprice)
    eq(#rows, 10); eq(rows[1].id, 1, "lowest outlay first"); eq(rows[1].band, "likely")
    eq(D.LevelUp(items, 5, dprice)[1].band, "guaranteed"); eq(D.LevelUp(items, 45, dprice)[1].band, "unlikely")
    eq(#D.LevelUp(items, 60, dprice), 0, "no skill-ups from 60")
end

function T.test_job_resumes_at_cursor_new_scan_drops_cache()
    local D = load("Crafts", "Disenchant").Disenchant
    local items = {}
    for i = 1, 120 do items[i] = { id = i, buy = 10, info = { ilvl = 12, quality = 2, class = 4 } } end
    local job = D.NewJob(items, 1000)
    eq(D.RunJob(job, { price = dprice }), false, "50 a step"); eq(job.cursor, 50)
    job.paused = true
    eq(D.RunJob(job, { price = dprice }), false); eq(job.cursor, 50, "paused stays put")
    job.paused = false
    D.RunJob(job, { price = dprice }); eq(D.RunJob(job, { price = dprice }), true, "done after 3 steps"); eq(#job.rows, 120)
    eq(D.JobFor(job, items, 1000), job, "the same scan keeps the cache")
    assert(D.JobFor(job, items, 2000) ~= job, "a new scan drops it")
end

function T.test_never_list_excluded_everywhere()
    local D = load("Crafts", "Disenchant").Disenchant
    D.SetNever(7, true)
    local items = { { id = 7, buy = 10, info = { ilvl = 12, quality = 2, class = 4 } }, { id = 8, buy = 10, info = { ilvl = 12, quality = 2, class = 4 } } }
    eq(#D.Deals(items, { price = dprice, never = D.Never }), 1)
    eq(#D.Bags({ { id = 7, info = items[1].info }, { id = 8, info = items[2].info } }, { price = dprice, never = D.Never }), 1)
    eq(#D.LevelUp(items, 10, dprice, D.Never), 1)
    D.SetNever(7, false); eq(D.Never(7), false)
end

function T.test_buy_puts_one_on_the_list_at_the_deal_price()
    local ns = load("Crafts", "Shop", "Disenchant")
    _G.print = function() end
    local l = ns.Disenchant.BuyDeal({ id = 55, buy = 1234 })
    eq(l.id, 55); eq(l.need, 1); eq(l.max, 1234, "never above the deal's price")
end

---------------------------------------------------------------- F059: recipe already known / guild needs it
function T.test_recipe_state_known_alt_guild()
    local O = load("Overlay").Overlay
    local rec = { s = 1, i = 500, ri = 900, n = "Thing" }
    local o = { recipeOf = function(id) return id == 900 and rec or nil end, known = function() return nil end, guildNeed = function() return 0 end }
    eq(O.RecipeState(901, o), nil, "not a recipe")
    eq(O.RecipeState(900, o), nil, "nobody knows, nobody needs")
    o.known = function() return "" end
    eq(O.RecipeState(900, o).known, "")
    eq(O.RecipeTint(O.RecipeState(900, o))[1], 1, "known: red tint")
    o.known = function() return "Altname" end; o.guildNeed = function(id) return id == 500 and 3 or 0 end
    local s = O.RecipeState(900, o)
    eq(s.known, "Altname"); eq(s.guild, 3)
    eq(O.RecipeLine(s), "Recipe: Altname knows it; guild orders want 3")
    o.known = function() return nil end
    eq(O.RecipeTint(O.RecipeState(900, o))[2], 1, "guild needs it: green tint")
end

---------------------------------------------------------------- review fixes (round 1)
function T.test_add_never_merges_into_a_guild_order_line()
    local Q = load("Queue").Queue
    _G.TorporSimCharDB = { queue = { items = { { spellId = 200, qty = 2, orderId = 12 } } } }
    Q.Add(200, 5, env({ [2841] = 1, [2318] = 1 }))
    local items = _G.TorporSimCharDB.queue.items
    eq(items[1].qty, 2, "the order's line keeps the order's count"); eq(#items, 2); eq(items[2].qty, 5)
end

function T.test_lines_without_reagents_use_the_crafts_data()
    local ns = load("Crafts", "Queue")
    ns.Crafts.Data = function() return { profs = { Blacksmithing = { recipes = { { s = 200, i = 7000, c = 1, r = { 2841, 4, 2318, 1 } } } } } } end
    local d = ns.Queue.Demand({ { spellId = 200, qty = 2 } }, ns.Queue.Lookup())
    eq(d[2841], 8, "pasted line from the site: reagents from the guild pack"); eq(d[2318], 2)
end

function T.test_buy_one_never_raises_the_players_cap()
    local ns = load("Crafts", "Shop", "Disenchant")
    _G.print = function() end
    local mine = ns.Shop.AddItem(55, 5, "manual", "mine"); mine.max = 500
    local l = ns.Disenchant.BuyDeal({ id = 55, buy = 1234 })
    eq(l.max, 500, "the cheaper cap the player set stays")
end

function T.test_route_paid_keeps_the_pick_when_not_cost()
    local CB = load("Crafts").Crafts
    local a = { s = 1, n = "Known", src = "start", req = 1, y = 100, g = 110, gr = 120, r = {} }
    local b = { s = 2, n = "Trainable", src = "trainer", fee = 500, req = 1, y = 100, g = 110, gr = 120, r = {} }
    local recs = { { rec = a, learned = true }, { rec = b } }
    local o = { from = 1, to = 11, cap = 75, pick = "crafts", cost = function(rec) return rec.n == "Known" and 100 or 80 end, learnCost = function(rec) return rec.fee end }
    eq(CB.RoutePaid(recs, o).steps[1].rec.n, CB.Route(recs, o).steps[1].rec.n, "fewest crafts: copper does not decide")
end

---------------------------------------------------------------- review fixes (round 2)
function T.test_second_deal_on_the_same_item_raises_a_deal_line()
    local ns = load("Crafts", "Shop", "Disenchant")
    _G.print = function() end
    ns.Disenchant.BuyDeal({ id = 55, buy = 800 })
    local l = ns.Disenchant.BuyDeal({ id = 55, buy = 1234 })
    eq(l.need, 2); eq(l.max, 1234, "both deals stay buyable")
end

function T.test_pending_counts_only_what_one_click_asks()
    local ns = load("Queue")
    local Q = ns.Queue
    _G.print = function() end
    _G.TorporSimCharDB = { queue = { items = { { spellId = 1, qty = 150, reagents = { { id = 3371, need = 1 } } } } } }
    _G.BuyMerchantItem = function() end
    _G.GetMoney = function() return 1e9 end
    eq(Q.Shortfall()[3371], 150)
    Q.BuyRow({ id = 3371, index = 1, qty = 150, purchases = 30, cost = 100 }) -- stacks of 5: one click asks 20 stacks
    eq(Q.Shortfall()[3371], 50, "the 50 a click did not ask for stay on the strip")
end

return T
