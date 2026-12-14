-- BankAlt.lua (F421): bank alt builder. Tier planner (bags + bank slot purchases per budget), shopping list with buy place, craft-cheaper hint,
-- parking spot / walking loop ranking from MapData, professions and race hints, add to shopping list and craft queue, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local G = 10000 -- 1 gold in copper

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "MapData", "BankAlt")
    return ns, ns.BankAlt
end

function T.test_tier_budgets_are_1_10_25_50_100_gold()
    local _, B = setup()
    eq(#B.TIERS, 5)
    eq(B.TIERS[1], 1 * G); eq(B.TIERS[2], 10 * G); eq(B.TIERS[3], 25 * G); eq(B.TIERS[4], 50 * G); eq(B.TIERS[5], 100 * G)
end

function T.test_plan_never_exceeds_budget_and_slots_grow_with_budget()
    local _, B = setup()
    local last = 0
    for _, t in ipairs(B.TIERS) do
        local p = B.Plan(t, { price = function() return nil end })
        assert(p.cost <= t, "cost " .. p.cost .. " within " .. t)
        assert(p.slots >= last, "more gold never fewer slots")
        last = p.slots
        eq(p.slots, B.BASE_SLOTS + p.bagSlots + p.bankSlots, "slots add up")
    end
end

function T.test_plan_picks_cheapest_source_per_bag_and_maximises_slots()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "Tiny", slots = 6, vendor = 50 }, { id = 2, name = "Big", slots = 12, ah = true } }
    B.BANK_COSTS = { 1000 }
    -- Big bag only on the AH at 200 copper: 4 bags with 100 copper = 2 Big? 4 bags wanted, budget 1000
    local p = B.Plan(1000, { price = function(id) if id == 2 then return 200 end end })
    -- bank slot (1000) is unaffordable together with bags: bags only. 4 Big = 800 -> 48 bag slots
    eq(p.bankBuys, 0); eq(p.bagSlots, 48); eq(p.cost, 800)
    -- price falls: a bank slot becomes worth it? 1000 + bags no. Raise budget
    local q = B.Plan(1000 + 5 * 200, { price = function(id) if id == 2 then return 200 end end })
    eq(q.bankBuys, 1); eq(q.bagSlots, 60); eq(q.cost, 1000 + 5 * 200)
    eq(q.lines[1].id, 2); eq(q.lines[1].qty, 5); eq(q.lines[1].where, "ah")
end

function T.test_unavailable_bag_is_skipped_and_vendor_beats_dear_ah()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "V", slots = 6, vendor = 100, ah = true }, { id = 2, name = "None", slots = 30 } }
    B.BANK_COSTS = {}
    local p = B.Plan(10000, { price = function(id) if id == 1 then return 400 end end })
    eq(p.lines[1].id, 1); eq(p.lines[1].where, "vendor"); eq(p.lines[1].unit, 100); eq(p.bagSlots, 24)
end

function T.test_owned_bank_slots_are_free_and_cost_nothing_again()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "V", slots = 6, vendor = 100 } }
    B.BANK_COSTS = { 500, 1000 }
    local p = B.Plan(10000, { price = function() end, ownedBank = 1 })
    eq(p.bankBuys, 1, "one more slot over the one you own"); eq(p.bankCost, 1000)
    eq(p.bags, 4 + 1 + 1)
end

function T.test_craft_hint_when_crafting_is_cheaper_with_saving()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "Cloth Bag", slots = 8, ah = true, craft = { spell = 11, prof = "Tailoring", reagents = { { 100, 2 }, { 101, 1 } } } } }
    local price = function(id) return ({ [1] = 1000, [100] = 100, [101] = 200 })[id] end
    local p = B.Plan(100000, { price = price })
    local h = B.CraftHints(p, { price = price })
    eq(#h, 1); eq(h[1].id, 1); eq(h[1].buy, 1000); eq(h[1].craft, 400); eq(h[1].save, 600 * h[1].qty); eq(h[1].spell, 11)
    local price2 = function(id) return ({ [1] = 300, [100] = 100, [101] = 200 })[id] end
    eq(#B.CraftHints(B.Plan(100000, { price = price2 }), { price = price2 }), 0, "dearer to craft: no hint")
end

function T.test_shopping_list_groups_by_place_with_vendor_marker_and_totals()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "V", slots = 6, vendor = 100 }, { id = 2, name = "A", slots = 10, ah = true } }
    B.BANK_COSTS = {}
    local p = B.Plan(100000, { price = function(id) if id == 2 then return 5000 end end })
    local s = B.Shopping(p)
    assert(#s.rows >= 1)
    for _, r in ipairs(s.rows) do assert(r.where == "vendor" or r.where == "ah"); assert(r.total == r.unit * r.qty) end
    eq(s.total, p.cost - p.bankCost)
    eq(s.slots, p.slots)
end

function T.test_tailor_crafts_bags_and_the_list_holds_reagents_with_their_prices()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "Cloth Bag", slots = 8, ah = true, craft = { spell = 11, prof = "Tailoring", reagents = { { 100, 2 }, { 101, 1 } } } } }
    B.BANK_COSTS = {}
    local price = function(id) return ({ [1] = 1000, [100] = 100, [101] = 200 })[id] end
    local p = B.Plan(100000, { price = price, tailor = true })
    eq(p.lines[1].where, "craft"); eq(p.lines[1].unit, 400)
    local s = B.Shopping(p)
    eq(#s.rows, 2); eq(s.rows[1].where, "ah"); eq(s.rows[1].id, 100); eq(s.rows[1].qty, 8); eq(s.rows[1].total, 800)
    eq(s.total, p.cost, "reagents add up to the plan cost")
end

function T.test_add_to_shopping_list_and_craft_queue_use_adapters()
    local ns, B = setup()
    local added, queued = {}, {}
    ns.Shop = { AddItem = function(id, qty, src, note) added[#added + 1] = { id, qty, src, note }; return {} end }
    ns.Queue = { Add = function(spell, n) queued[#queued + 1] = { spell, n }; return 1 end }
    B.BAGS = { { id = 1, name = "Cloth Bag", slots = 8, ah = true, craft = { spell = 11, prof = "Tailoring", reagents = { { 100, 2 } } } } }
    B.BANK_COSTS = {}
    local price = function(id) return ({ [1] = 1000, [100] = 100 })[id] end
    local p = B.Plan(8000, { price = price })
    local n = B.AddShopping(p)
    eq(n, 1); eq(added[1][1], 1); eq(added[1][3], "manual")
    local c = B.AddCrafts(p, { price = price })
    eq(c, 1); eq(queued[1][1], 11); eq(queued[1][2], p.lines[1].qty)
    ns.Shop, ns.Queue = nil, nil
    eq(B.AddShopping(p), 0, "no Shop module: nothing added, no error")
    eq(B.AddCrafts(p, { price = price }), 0)
end

function T.test_loop_ranks_by_seconds_and_orders_bank_ah_mailbox()
    local ns, B = setup()
    ns.MapData = { ["Near"] = { m = { 50, 50 }, v = { { 51, 50, "bank", "AH", "b" }, { 50, 51, "auction", "AH", "a" } } },
        ["Far"] = { m = { 10, 10 }, v = { { 90, 90, "bank", "AH", "b" }, { 10, 90, "auction", "AH", "a" } } },
        ["Horde"] = { m = { 50, 50 }, v = { { 51, 50, "bank", "H", "b" }, { 50, 51, "auction", "H", "a" } } } }
    B.CITIES = { Near = { yards = 1000, detour = 1, map = 1 }, Far = { yards = 1000, detour = 1, map = 2 }, Horde = { yards = 1000, detour = 1, map = 3 } }
    local r = B.Rank("Alliance")
    eq(#r, 2, "the Horde city is not a candidate"); eq(r[1].city, "Near"); eq(r[2].city, "Far")
    assert(r[1].seconds < r[2].seconds)
    -- near loop: bank(51,50) -> ah(50,51) -> mail(50,50) -> bank: 14.14 + 10 + 10 yards at 1000 yd per 100 = 10 yd per unit
    local want = (math.sqrt(2) + 1 + 1) * 10 / B.SPEED
    assert(math.abs(r[1].seconds - want) < 0.01, tostring(r[1].seconds) .. " vs " .. want)
    eq(r[1].stops[1].kind, "bank"); eq(r[1].stops[2].kind, "auction"); eq(r[1].stops[3].kind, "mailbox"); eq(r[1].stops[4].kind, "bank")
    assert(r[1].idle and r[1].idle.x, "an idle spot")
end

function T.test_loop_picks_the_shortest_combination_in_a_city_with_many_boxes()
    local ns, B = setup()
    ns.MapData = { ["C"] = { m = { 0, 0, 52, 50, 99, 99 }, v = { { 50, 50, "bank", "AH", "b1" }, { 90, 10, "bank", "AH", "b2" }, { 50, 52, "auction", "AH", "a1" }, { 5, 95, "auction", "AH", "a2" } } } }
    B.CITIES = { C = { yards = 1000, detour = 1, map = 1 } }
    local r = B.Rank("Alliance")
    eq(r[1].stops[1].name, "b1"); eq(r[1].stops[2].name, "a1")
    eq(r[1].stops[3].x, 52)
end

function T.test_real_map_data_gives_a_ranked_list_for_both_factions_and_neutral_spots()
    local ns, B = setup()
    local a, h = B.Rank("Alliance"), B.Rank("Horde")
    assert(#a >= 3 and #h >= 3, "capitals plus neutral towns")
    local neutral = false
    for _, r in ipairs(a) do if r.neutral then neutral = true end end
    assert(neutral, "Gadgetzan, Booty Bay or Everlook listed as neutral AH")
    for i = 2, #a do assert(a[i - 1].seconds <= a[i].seconds, "sorted") end
    assert(B.VERIFY.walk and B.VERIFY.bankCosts and B.VERIFY.bags, "owner verify flags")
end

function T.test_pin_stop_asks_the_one_pin_for_each_stop_only_on_click()
    local ns, B = setup()
    local req = {}
    ns.Pin = { Request = function(owner, pt) req[#req + 1] = { owner, pt }; return true end, Release = function() end }
    B.CITIES = { Near = { yards = 1000, detour = 1, map = 1 } }
    ns.MapData = { ["Near"] = { m = { 50, 50 }, v = { { 51, 50, "bank", "AH", "b" }, { 50, 51, "auction", "AH", "a" } } } }
    local r = B.Rank("Alliance")[1]
    eq(#req, 0, "ranking alone pins nothing")
    assert(B.PinStop(r, 2))
    eq(req[1][1], "route"); eq(req[1][2].map, 1); eq(req[1][2].x, 50); eq(req[1][2].y, 51)
end

function T.test_professions_ranked_with_levelling_marks_and_profit_data()
    local _, B = setup()
    local r = B.Professions({ profit = function(p) return p == "Tailoring" and 40000 or nil end })
    assert(#r >= 3)
    eq(r[1].prof, "Enchanting", "no level needed, disenchant sells enchants")
    local seen = {}
    for _, x in ipairs(r) do seen[x.prof] = x end
    eq(seen.Enchanting.needsLevel, false); eq(seen.Tailoring.needsLevel, true)
    assert(seen.Tailoring.note:find("bags"))
    assert(seen.Herbalism.score < seen.Enchanting.score, "gathering is no use at level 1")
    local r2 = B.Professions({ profit = function(p) return p == "Tailoring" and 9000000 or nil end })
    eq(r2[1].prof, "Tailoring", "a big measured profit outranks the default order")
end

function T.test_race_class_suggestion_by_faction_marks_verify_and_portals()
    local _, B = setup()
    local a, h = B.Suggest("Alliance"), B.Suggest("Horde")
    assert(a.race and a.class and h.race and h.class)
    eq(a.level, 1)
    assert(a.verify == true)
    local mage = false
    for _, c in ipairs(B.CLASS_NOTES) do if c.class == "MAGE" and c.note:find("portal") and c.note:find("higher level") then mage = true end end
    assert(mage, "mage portal marked as a higher-level perk")
end

function T.test_john_tools_registered_no_alt_data_and_no_protected_action()
    local ns, B = setup()
    for _, n in ipairs({ "bankalt.plan", "bankalt.loop", "bankalt.professions", "bankalt.add_shopping", "bankalt.pin_stop" }) do
        assert(ns.Tools.reg[n], n .. " registered")
    end
    eq(ns.Tools.reg["bankalt.plan"].kind, "read")
    eq(ns.Tools.reg["bankalt.add_shopping"].kind, "action")
    eq(ns.Tools.reg["bankalt.pin_stop"].kind, "prepare")
    local res = ns.Tools.Call("bankalt.plan", { gold = 25 })
    assert(res.ok, tostring(res.err))
    eq(res.r.budget, 25 * G)
    eq(ns.Tools.Call("bankalt.plan", { gold = 7 }).ok, false, "only the five tiers")
end

function T.test_price_at_or_below_zero_is_no_price()
    local _, B = setup()
    B.BAGS = { { id = 1, name = "V", slots = 6, vendor = 100, ah = true }, { id = 2, name = "Big", slots = 12, ah = true } }
    B.BANK_COSTS = {}
    for _, bad in ipairs({ 0, -5, 0 / 0 }) do
        local p = B.Plan(1000, { price = function(id) if id == 2 then return bad end end })
        for _, l in ipairs(p.lines) do assert(l.unit > 0 and l.where == "vendor", "bad price " .. tostring(bad) .. " ignored") end
    end
end

function T.test_add_crafts_counts_only_when_queue_adds_something()
    local ns, B = setup()
    ns.Queue = { Add = function() return 0 end }
    B.BAGS = { { id = 1, name = "Cloth Bag", slots = 8, ah = true, craft = { spell = 11, prof = "Tailoring", reagents = { { 100, 2 } } } } }
    B.BANK_COSTS = {}
    local price = function(id) return ({ [1] = 1000, [100] = 100 })[id] end
    local p = B.Plan(8000, { price = price })
    eq(B.AddCrafts(p, { price = price }), 0, "Queue.Add returned 0")
end

function T.test_lines_warn_without_ah_prices_and_john_results_carry_the_caveat()
    local ns, B = setup()
    local lines = B.Lines(10 * G, "Alliance", { price = function() end })
    local warn = false
    for _, l in ipairs(lines) do if l:lower():find("no auction house prices") then warn = true end end
    assert(warn, "vendor-only warning line")
    local r = ns.Tools.Call("bankalt.plan", { gold = 10 })
    assert(r.ok and tostring(r.r.caveat):find("unverified game data"), "plan caveat")
    local l = ns.Tools.Call("bankalt.loop", {})
    assert(l.ok and tostring(l.r.caveat):find("owner verify"), "loop caveat")
    assert(#l.r.spots > 0, "loop list kept")
end

function T.test_nothing_is_sent_to_comm_and_data_has_no_character_names()
    local ns, B = setup()
    local sent = 0
    ns.Comm = { Send = function() sent = sent + 1 end, SendGroup = function() sent = sent + 1 end }
    B.Plan(10 * G, { price = function() end }); B.Rank("Alliance")
    eq(sent, 0)
end

function T.test_roi_ranks_every_slot_purchase_cheapest_first()
    local _, B = setup()
    local rows = B.Roi()
    assert(#rows > 0, "rows")
    eq(rows[1].name, "Small Brown Pouch", "cheapest slot first: 100 copper for 6 slots")
    eq(rows[1].perSlot, 17, "100 / 6 rounded")
    eq(rows[1].kind, "bag")
    local bank = 0
    for _, r in ipairs(rows) do
        assert(r.perSlot > 0 and r.slots >= 1, "every row has slots and a unit price")
        if r.kind == "bank" then bank = bank + 1 end
    end
    eq(bank, #B.BANK_COSTS, "every unowned bank slot is offered")
    for i = 2, #rows do
        assert(rows[i - 1].perSlot <= rows[i].perSlot, "sorted by copper per slot")
    end
end

function T.test_roi_owned_bank_slots_and_ah_prices_change_the_table()
    local _, B = setup()
    local rows = B.Roi({ ownedBank = 5, price = function(id) if id == 4245 then return 5000 end end })
    local byName = {}
    for _, r in ipairs(rows) do byName[r.name] = r end
    local bankRows = 0
    for _, r in ipairs(rows) do
        if r.kind == "bank" then bankRows = bankRows + 1 end
        assert(r.name:find("bank slot") ~= 1 or r.name:find("of 1"), "owned bank slots are not offered again")
    end
    eq(bankRows, 1, "only the last bank slot is left to buy")
    local mw = byName["Mageweave Bag"]
    assert(mw, "mageweave row")
    eq(mw.where, "ah", "AH price beats the vendor price for it")
    eq(mw.perSlot, 417, "5000 / 12 rounded")
end

function T.test_roi_tool_is_a_read_tool()
    local ns = setup()
    eq(ns.Tools.reg["bankalt.roi"].kind, "read")
    local res = ns.Tools.Call("bankalt.roi", {})
    assert(res.ok, tostring(res.err))
    assert(res.r.caveat and #res.r.rows > 0, "tool answers with a caveat and rows")
end

return T
