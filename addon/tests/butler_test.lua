-- Butler.lua (John's to-do list and the bags overview) with a fake client: the sections, the gold goals (order, "Ready", the bar),
-- the spells to train, the profession and riding goals, quest needs, the cross-character search, the filter chips, the Baganator marks.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local G = 10000
local function load()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Butler")
    _G.CreateFrame = cf
    return ns.Butler, ns
end

function T.test_sections()
    local B = load()
    eq(B.Categorize({ quest = true, kind = "hide" }), "quest", "quest item, even soulbound")
    eq(B.Categorize({ questNeed = { title = "X", more = 2 } }), "quest", "needed by a quest")
    eq(B.Categorize({ upgrade = true, price = 100 }), "look", "an upgrade is looked at before it is sold")
    eq(B.Categorize({ kind = "hide" }), nil, "soulbound, no use")
    eq(B.Categorize({ kind = "kept", price = 500 }), "keep", "class reagent / plan / Keep")
    eq(B.Categorize({ kind = "notnow" }), "keep", "vendor food")
    eq(B.Categorize({ wait = true, price = 300, net = 280 }), "wait", "John says wait")
    eq(B.Categorize({ vendorBetter = true, vendorTotal = 50, price = 40 }), "sell", "vendor pays more")
    eq(B.Categorize({ price = 300, net = 280, vendorTotal = 20 }), "auction")
    eq(B.Categorize({ boe = true, vendorBetter = true, vendorTotal = 10 }), "look", "an unpriced BoE is worth a look")
    eq(B.Categorize({ boe = true, price = 900, net = 850 }), "auction", "a priced BoE goes to the auction")
    eq(B.Categorize({}), nil, "nothing known: no section")
    -- the to-do sections: counts and totals; quantities multiply the unit values; the footer counts sell + auction only
    local facts = {
        [1] = { id = 1, name = "Linen", price = 100, net = 90, vendorTotal = 10 },
        [2] = { id = 2, name = "Grey", vendorBetter = true, vendorTotal = 25 },
        [3] = { id = 3, name = "Wait", wait = true, price = 500, net = 470 },
        [4] = { id = 4, name = "Ankh", kind = "kept" },
    }
    local secs, foot = B.ToDo({ { id = 1, n = 5 }, { id = 2, n = 2 }, { id = 3, n = 1 }, { id = 4, n = 3 } }, function(id) return facts[id] end)
    eq(secs.auction.count, 1); eq(secs.auction.total, 450, "5 x 90 net"); eq(secs.auction.items[1].each, 90)
    eq(secs.sell.total, 50, "2 x 25"); eq(secs.wait.count, 1); eq(secs.keep.count, 1)
    eq(foot.items, 7, "5 linen + 2 grey"); eq(foot.total, 500)
    eq(B.MarkFor(facts[1]), "sell"); eq(B.MarkFor(facts[4]), "keep"); eq(B.MarkFor({ upgrade = true }), "upgrade"); eq(B.MarkFor(facts[3]), nil)
end

function T.test_facts_from_the_client()
    local B, ns = load()
    _G.TorporSimCharDB = { sell = { keep = { [7] = true } } }
    _G.GetItemInfo = function(id)
        if id == 5 then return "Boots", nil, 2, 20, 15, nil, nil, nil, "INVTYPE_FEET", "i5", 300, 4, 2, 2 end -- BoE armour
        if id == 6 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i6", 12, 15, 0, 0 end
        if id == 7 then return "Kept Thing", nil, 1, 1, 0, nil, nil, nil, "", "i7", 5, 7, 0, 0 end
        if id == 17030 then return "Ankh", nil, 1, 1, 0, nil, nil, nil, "", "ia", 10, 7, 0, 0 end
    end
    local ctx = B.Context()
    eq(B.Categorize(B.Facts(5, ctx)), "look", "unpriced BoE")
    eq(B.Facts(5, ctx).boe, true); eq(B.Facts(5, ctx).bound, nil)
    eq(B.Categorize(B.Facts(5, ctx, { bound = true })), nil, "a bound pair of boots is nothing to do")
    eq(B.Categorize(B.Facts(6, ctx)), "sell", "vendor trash"); eq(B.Facts(6, ctx).vendorTotal, 12, "unit value")
    eq(B.Categorize(B.Facts(7, ctx)), "keep", "marked Keep on the Sell page")
    eq(B.Categorize(B.Facts(17030, ctx)), "keep", "a shaman's Ankh")
    eq(B.Categorize(B.Facts(6, ctx, { quest = true })), "quest")
    assert(ns.Sell, "Sell is reused")
end

function T.test_gold_goals_order_and_ready()
    local B = load()
    local goals, met = B.Goals(150 * G, { { key = "spells", cost = 30 * G }, { key = "prof", cost = 100 * G }, { key = "ride", cost = 900 * G } })
    eq(met, 2, "30 + 100 covered, 900 not")
    eq(goals[1].ready, true); eq(goals[2].ready, true); eq(goals[3].ready, false)
    eq(goals[2].need, 130 * G, "cumulative: each goal only after the ones before it")
    eq(goals[3].have, 20 * G, "what is left after goals 1 and 2"); eq(goals[3].toGo, 880 * G)
    eq(goals[1].have, 30 * G, "a met goal is full")
    local g2, m2 = B.Goals(20 * G, { { cost = 30 * G }, { cost = 5 * G } })
    eq(m2, 0, "the cheap second goal is not met while the first is not"); eq(g2[2].have, 0); eq(g2[2].toGo, 15 * G); eq(g2[1].toGo, 10 * G)
    local g3, m3 = B.Goals(0, {})
    eq(#g3, 0); eq(m3, 0)
    eq(B.GoalText({ ready = true }, function(c) return c .. "c" end), "|cff4CC26AReady|r")
    eq(B.GoalText({ ready = false, toGo = 5 }, function(c) return c .. "c" end), "5c to go")
end

function T.test_spells_to_train()
    local B = load()
    local svc = { { name = "Lightning Bolt", rank = "Rank 8", level = 56, cost = 3 * G }, { name = "Earth Shock", rank = "Rank 7", level = 58, cost = 4 * G },
        { name = "Chain Heal", rank = "Rank 3", level = 60, cost = 5 * G }, { name = "Totem", level = 62, cost = 6 * G }, { name = "X", level = 62, cost = G } }
    local now, nxt = B.SpellsToTrain(svc, 60)
    eq(now.n, 3); eq(now.cost, 12 * G)
    eq(nxt.level, 62); eq(nxt.n, 2); eq(nxt.cost, 7 * G)
    local n2, x2 = B.SpellsToTrain(svc, 57)
    eq(n2.n, 1); eq(x2.level, 58); eq(x2.n, 1)
    local n3, x3 = B.SpellsToTrain({}, 60)
    eq(n3.n, 0); eq(x3, nil)
    local g = B.SpellGoal(svc, 61)
    eq(g.cost, 12 * G, "trainable now first"); eq(g.n, 3)
    local g2 = B.SpellGoal({ { name = "Totem", level = 62, cost = 6 * G } }, 60)
    eq(g2.cost, 6 * G, "nothing now: the next level's spells"); eq(g2.level, 62)
    eq(B.SpellGoal({}, 60), nil)
end

function T.test_profession_and_riding_goals()
    local B = load()
    local pd = { ranks = { { name = "Apprentice", cap = 75, fee = 10, min = 0, level = 5 }, { name = "Journeyman", cap = 150, fee = 500, min = 50, level = 10 },
        { name = "Expert", cap = 225, fee = 5000, min = 125, level = 20 } },
        recipes = { { s = 1, n = "A", src = "trainer", fee = 100, req = 120 }, { s = 2, n = "B", src = "trainer", fee = 200, req = 140 },
            { s = 3, n = "C", src = "trainer", fee = 300, req = 100 }, { s = 4, n = "D", src = "vendor", req = 1 } } }
    local g = B.ProfGoal("Leatherworking", pd, { skill = 130, max = 150 }, { s3 = "" }, 30)
    eq(g.label, "Expert Leatherworking and 1 recipe"); eq(g.recipes, 1, "A only: B needs 140, C is known, D is a vendor recipe")
    eq(g.cost, 5000 + 100, "rank fee + the trainer recipes up to skill 130")
    local g2 = B.ProfGoal("Leatherworking", pd, { skill = 145, max = 150 }, { s3 = "" }, 30)
    eq(g2.label, "Expert Leatherworking and 2 recipes"); eq(g2.cost, 5300)
    eq(B.ProfGoal("Leatherworking", pd, { skill = 60, max = 150 }, {}, 30).detail, "at skill 125", "the rank needs more skill first")
    eq(B.ProfGoal("Leatherworking", pd, { skill = 225, max = 225 }, { s1 = "", s2 = "", s3 = "" }, 30), nil, "nothing left")
    local r = B.RidingGoal(46, {}, false)
    eq(r.label, "Apprentice Riding at level 40"); eq(r.cost, 100 * G); eq(r.away, 0)
    local r2 = B.RidingGoal(46, { [33388] = true }, true)
    eq(r2.label, "Journeyman Riding at level 60"); eq(r2.cost, 900 * G, "Honored: 10% off"); eq(r2.away, 14)
    eq(B.RidingGoal(60, { [33388] = true, [33391] = true }, false), nil)
end

function T.test_quest_needs()
    local B = load()
    local needs = B.QuestNeeds({ { title = "Darkspear Islands Clash", objectives = { { text = "Tiger Fang: 3/5", have = 3, need = 5 }, { text = "Slay 10", have = 10, need = 10, done = true } } },
        { title = "Other", objectives = { { text = "2/4 Linen Cloth", have = 2, need = 4 } } } })
    eq(needs["tiger fang"].title, "Darkspear Islands Clash"); eq(needs["tiger fang"].more, 2)
    eq(needs["linen cloth"].more, 2, "retail-style text order")
    eq(needs["slay"], nil, "done objectives are not needs")
end

function T.test_cross_character_search()
    local B = load()
    local chars = {
        ["Torpor-Realm"] = { name = "Torpor", bags = { { 1, 5 }, { 2, 1 } }, bank = { { 1, 20 } } },
        ["Alt-Realm"] = { name = "Alt", bags = { { 1, 3 } }, bank = { { 3, 1 } } },
    }
    local names = { [1] = "Linen Cloth", [2] = "Hearthstone", [3] = "Wool Cloth" }
    local function nameOf(id) return names[id] end
    local all = B.Entries(chars, "all", "Torpor-Realm")
    eq(#all, 5)
    eq(#B.Entries(chars, "bags", "Torpor-Realm"), 2); eq(#B.Entries(chars, "bank", "Torpor-Realm"), 1)
    local rows = B.Search(all, "cloth", nameOf)
    eq(#rows, 3, "linen on Torpor (bags + bank together), linen on Alt, wool on Alt")
    eq(rows[1].name, "Linen Cloth"); eq(rows[1].char, "Alt"); eq(rows[1].n, 3)
    eq(rows[2].char, "Torpor"); eq(rows[2].n, 25, "bags and bank summed per character")
    eq(rows[3].name, "Wool Cloth")
    eq(#B.Search(all, "LINEN", nameOf), 2, "case-insensitive")
    eq(#B.Search(all, "", nameOf), 4, "empty query: everything, per item and character")
end

function T.test_filter_chips()
    local B = load()
    local facts = {
        [1] = { id = 1, cls = 7, price = 100, net = 90, reagent = true },                -- cloth: material, to sell, for my crafts
        [2] = { id = 2, cls = 4, boe = true, upgrade = true, vendorTotal = 20000 },     -- BoE upgrade
        [3] = { id = 3, cls = 0, food = true, kind = "notnow" },
        [4] = { id = 4, cls = 12, quest = true },
        [5] = { id = 5, cls = 15, wanted = true, onAuction = true, price = 20000, net = 19000 },
    }
    local function f(id) return facts[id] end
    local entries = { { id = 1, n = 200 }, { id = 2, n = 1 }, { id = 3, n = 4 }, { id = 4, n = 1 }, { id = 5, n = 1 } }
    local function ids(chips) local out = {}; for _, g in ipairs(B.Grid(entries, f, chips)) do for _, it in ipairs(g.items) do out[#out + 1] = it.id end end; table.sort(out); return table.concat(out, ",") end
    eq(ids({}), "1,2,3,4,5", "no chip: all")
    eq(ids({ upgrade = true }), "2"); eq(ids({ tosell = true }), "1,5"); eq(ids({ crafts = true }), "1"); eq(ids({ goals = true }), "5")
    eq(ids({ gear = true }), "2"); eq(ids({ boe = true }), "2"); eq(ids({ mats = true }), "1"); eq(ids({ quest = true }), "4")
    eq(ids({ food = true }), "3"); eq(ids({ auction = true }), "5")
    eq(ids({ over1g = true }), "1,2,5", "200 x 90c = 1g 80s; a 2g vendor item; a 2g auction")
    eq(ids({ food = true, quest = true }), "3,4", "chips add up (any of them)")
    local groups = B.Grid(entries, f, {})
    eq(groups[1].key, "quest", "grouped by what to do, in the to-do order"); eq(groups[1].label, "Quest items")
end

function T.test_page_builds_with_a_fake_client()
    local function newFrame()
        local fr = { text = "", scripts = {} }
        return setmetatable(fr, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "IsVisible" or k == "IsShown" then return function() return true end end
            if k == "HasFocus" or k == "GetChecked" then return function() return false end end
            if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" then return function() return 300 end end
            if k == "CreateFontString" or k == "CreateTexture" or k == "GetFontString" then return function() return newFrame() end end
            return function(s) return s end
        end })
    end
    Mock.reset()
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.GetMoney = function() return 150 * G end
    _G.GetItemInfo = function(id) return "Item" .. id, nil, 1, 1, 1, nil, nil, nil, "", "i", 50, 7, 0, 0 end
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { name = "Torpor", class = "shaman", money = 150 * G, bags = { { 1, 2 } } }, ["Alt-Realm"] = { name = "Alt", money = 5 * G, bags = { { 2, 1 } } } } }
    _G.TorporSimCharDB = { butler = { trainer = { at = 1, npc = "Farseer", zone = "Ironforge", sub = "The Forlorn Cavern", services = { { name = "Bolt", level = 60, cost = G } } } } }
    local ns = Mock.load("Diagnostics", "Json", "UI", "Panels", "Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "Chars", "GuildData", "Crafts", "Transfer", "Butler")
    local B = ns.Butler
    local pg = assert(B.Build(newFrame()), "the page builds")
    pg:Refresh()
    local todo = pg.V.rows
    assert(#todo > 0, "the to-do list has rows")
    local found
    for _, r in ipairs(todo) do if r.text and r.text:find("Train 1 new spell") then found = r end end
    assert(found, "the jobs section offers the spell"); assert(found.text:find("The Forlorn Cavern in Ironforge"), found.text)
    pg:SetView("bags"); pg:Refresh()
    assert(pg.V.flow and pg.V.flow.cell, "the bag view is laid out by B.Flow")
    for _, pl in ipairs(pg.V.flow.places) do assert(pl.x + pl.w <= pg.V.flowW, "a group never overflows the width") end
    -- plan a move from the grid: the Send to... panel plans a job; the to-do of the source lists it
    _G.TorporSimDB.chars["Torpor-Realm"].realm, _G.TorporSimDB.chars["Alt-Realm"].realm = "Realm", "Realm"
    pg:Pick({ 1 })
    local X = ns.Transfer
    eq(#X.DB(), 0, "nothing planned before a destination is picked")
    pg:SetView("todo"); pg:Refresh()
    X.Plan(X.DB(), { item = 1, qty = 2, from = "Torpor-Realm", place = "bags", to = "Alt-Realm" }, {}, _G.TorporSimDB.chars)
    pg:Refresh()
    local mail
    for _, r in ipairs(pg.V.rows) do if r.text == "Mail to Alt: 2 items" then mail = r end end
    assert(mail, "the source's to-do lists the mail")
    eq(mail.sub, "at a mailbox"); X.atMail = true; pg:Refresh()
    for _, r in ipairs(pg.V.rows) do if r.text == "Mail to Alt: 2 items" then mail = r end end
    eq(mail.btn, "Prepare mail", "at the mailbox: the button")
    X.atMail = false
    pg:Pick(nil, true)
    pg:SetView("all"); pg:Refresh()
    local plain = pg.foot.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    assert(plain:find("All characters: 155g", 1, true), plain)
    _G.CreateFrame = nil
end

function T.test_baganator_corner_widget()
    local B = load()
    local reg, refreshed
    _G.Baganator = { API = { RegisterCornerWidget = function(label, id, onUpdate, onInit, pos) reg = { label = label, id = id, up = onUpdate, init = onInit, pos = pos } end,
        RequestItemButtonsRefresh = function() refreshed = true end } }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end, GetContainerNumFreeSlots = function() return 0 end,
        GetContainerItemInfo = function() return { itemID = 6, stackCount = 3 } end }
    _G.GetItemInfo = function(id) if id == 6 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i6", 12, 15, 0, 0 end end
    assert(B.HookBaganator(), "registered through the public API")
    eq(reg.id, "torporsim_john"); eq(reg.pos.corner, "top_left"); assert(refreshed, "asks Baganator to redraw")
    eq(B.marks[6], "sell")
    local fs = { SetText = function(s, t) s.t = t end }
    eq(reg.up(fs, { itemID = 6 }), true); assert(fs.t:find("%$"), "the To sell mark")
    eq(reg.up(fs, { itemID = 99 }), false, "no mark")
    eq(B.HookBaganator(), false, "once")
    _G.Baganator, _G.C_Container = nil, nil
end

function T.test_bag_grid_sizes_verdicts_and_clicks()
    local B = load()
    -- the narrowest pane: window 760 - side 160 - 24 = 576; the grid list leaves 4 + 22 -> 550 px
    eq(B.CELL, 40, "bag-slot size icons"); eq(B.Cols(550), 12, "12 icons a row at the narrowest window")
    assert(12 * B.CELL + 11 * B.GAP <= 550, "the row fits")
    eq(B.Cols(1190), 27, "the widest window"); eq(B.Cols(10), 1, "never zero columns")
    -- group totals for the headers
    local facts = { [1] = { id = 1, price = 100, net = 90 }, [2] = { id = 2, price = 300, net = 280 }, [3] = { id = 3, kind = "kept" } }
    local g = B.Grid({ { id = 1, n = 10 }, { id = 2, n = 1 }, { id = 3, n = 2 } }, function(id) return facts[id] end, {})
    eq(g[1].key, "auction"); eq(#g[1].items, 2); eq(g[1].total, 900 + 280, "Auction 2 · about 11s 80c")
    eq(B.GroupHead(g[1], function(c) return c .. "c" end), "Auction 2 · ~ 1180c")
    eq(B.GroupHead({ label = "Keep", items = { 1 }, total = 0 }, function(c) return c .. "c" end), "Keep 1", "no value: no total")
    -- John's verdict and reason on hover
    local c = function(x) return x .. "c" end
    eq(B.Verdict({ wait = true, price = 70, net = 60, avg = 100, lowest = 70 }, c), "Wait: price is 30% below average")
    eq(B.Verdict({ price = 100, net = 90 }, c), "Auction: you get about 90c each")
    eq(B.Verdict({ vendorBetter = true, vendorTotal = 25, net = 10, price = 12 }, c), "Sell to a vendor: it pays 25c, the auction about 10c")
    eq(B.Verdict({ vendorBetter = true, vendorTotal = 25 }, c), "Sell to a vendor: 25c each")
    eq(B.Verdict({ kind = "kept", why = "Class reagent" }, c), "Keep: Class reagent")
    eq(B.Verdict({ upgrade = true, gain = 4.5 }, c), "Look at it: possible upgrade (+4.5)")
    eq(B.Verdict({ boe = true }, c), "Look at it: binds when equipped, no auction price yet")
    eq(B.Verdict({ questNeed = { title = "Clash", more = 2 } }, c), "Quest: Clash needs 2 more")
    eq(B.Verdict({}, c), "Nothing to do")
    -- where an item is (for "Send to..."): per character and place, most first
    local src = B.Sources({ { id = 1, n = 3, key = "A-R", char = "A", where = "bags" }, { id = 1, n = 20, key = "B-R", char = "B", where = "bank" },
        { id = 1, n = 2, key = "A-R", char = "A", where = "bags" }, { id = 2, n = 9, key = "A-R", char = "A", where = "bags" } }, 1)
    eq(#src, 2); eq(src[1].name, "B"); eq(src[1].place, "bank"); eq(src[1].n, 20); eq(src[2].n, 5)
    -- right-click: Sell at a merchant, Auction at the auction house, nothing elsewhere
    local sellF, aucF = { vendorBetter = true, vendorTotal = 25 }, { price = 100, net = 90 }
    eq(B.ClickAction(sellF, { merchant = true }), "vendor"); eq(B.ClickAction(sellF, { ah = true }), nil)
    eq(B.ClickAction(aucF, { ah = true }), "post"); eq(B.ClickAction(aucF, { merchant = true }), nil)
    eq(B.ClickAction({ kind = "kept" }, { merchant = true, ah = true }), nil, "kept items are never sold by a click")
end

-- the default window (840 x 580): pane 840 - 160 - 24 = 656 wide, 580 - (58 + 30 + 40 + 4) - (24 + 4) = 420 high; the grid sits under
-- the view row and two chip rows (84 px) and over the footer bar (30): 656 - 4 - 22 = 630 x 306
local GRID_W, GRID_H = 630, 306
local function groups(sizes)
    local out = {}
    for i, n in ipairs(sizes) do local g = { key = "g" .. i, label = "Group " .. i, items = {} }; for k = 1, n do g.items[k] = { id = k } end; out[i] = g end
    return out
end
function T.test_flow_layout_fits_34_items_without_scrolling()
    local B = load()
    local fl = B.Flow(groups({ 2, 8, 15, 3, 2, 4 }), GRID_W, GRID_H)
    eq(fl.fits, true, "34 items in six groups fit the default window"); eq(fl.cell, 40, "full size when it fits")
    local shelves = {}
    for _, p in ipairs(fl.places) do shelves[p.y] = (shelves[p.y] or 0) + 1; assert(p.x + p.w <= GRID_W, "inside the width") end
    local several = false
    for _, n in pairs(shelves) do if n > 1 then several = true end end
    assert(several, "small groups share a row")
    -- more items: the icons shrink 40 -> 34 -> 30 before anything scrolls
    local mid = B.Flow(groups({ 8, 16, 12, 6, 4, 8 }), GRID_W, GRID_H)
    eq(mid.cell, 34, "54 items: one step smaller"); eq(mid.fits, true)
    local more = B.Flow(groups({ 10, 20, 12, 6, 4, 8 }), GRID_W, GRID_H)
    eq(more.cell, 30, "60 items: the smallest"); eq(more.fits, true)
    local full = B.Flow(groups({ 40, 60, 50, 30, 20, 40 }), GRID_W, GRID_H)
    eq(full.cell, 30, "the smallest size"); eq(full.fits, false, "only now it scrolls"); assert(full.height > GRID_H)
    local closed = groups({ 50 }); closed[1].closed = true
    eq(B.Flow(closed, GRID_W, GRID_H).places[1].rows, 0, "a collapsed group is its header only")
end

function T.test_writs_today_shopping_group_and_job_cap()
    local B = load()
    local W = "Craftsman's Writs"
    local writs = { { id = 100, ask = 200 }, { id = 101, ask = 201 }, { id = 102, ask = 202 } }
    local lines = { { id = 100, need = 3, note = W }, { id = 200, need = 3, note = W }, { id = 101, need = 2, note = W }, { id = 201, need = 2, note = W },
        { id = 102, need = 1, note = W }, { id = 202, need = 1, note = W }, { id = 12190, need = 3 }, { id = 2589, need = 20 }, { id = 4, need = 1 } }
    local wl, other = B.SplitShopping(lines, writs)
    eq(#wl, 6, "the writ plan's lines (writs and what they ask for)"); eq(#other, 3)
    local price = { [100] = 1000, [200] = 500, [101] = 2000, [201] = 100, [102] = 9, [202] = 9, [12190] = 300, [2589] = 10 }
    local w = B.WritsToday(wl, writs, { [102] = true }, function(id) return price[id] end)
    eq(w.n, 2, "one per writ a day, 102 turned in today"); eq(w.cost, 1000 + 500 + 2000 + 100)
    local adv = { [12190] = { verdict = "wait" }, [2589] = { verdict = "buy" } }
    local sh = B.ShoppingSummary(other, function(l) return l.id == 4 and 0 or l.need end, function(id) return adv[id] end, function(id) return price[id] end)
    eq(sh.n, 2, "id 4 is had already"); eq(sh.cost, 900 + 200); eq(sh.wait, 1)
    local jobs = {}
    for i = 1, 20 do jobs[i] = { text = "job " .. i } end
    local capped = B.CapJobs(jobs, 15, false)
    eq(#capped, 16); eq(capped[16].more, 5); eq(capped[16].text, "Show 5 more")
    eq(#B.CapJobs(jobs, 15, true), 20); eq(#B.CapJobs({ jobs[1] }, 15, false), 1)
end

function T.test_open_path_counts_expensive_calls()
    local B, ns = load()
    local R, calls = ns.PriceRule, { advice = 0, flips = 0, suggest = 0 }
    local scanAt = 1
    ns.AH.Latest = function() return { at = scanAt, items = {} } end
    local adv, fl, sug = R.BuyAdvice, R.FlipsText, R.Suggest
    R.BuyAdvice = function(...) calls.advice = calls.advice + 1; return adv(...) end
    R.FlipsText = function(...) calls.flips = calls.flips + 1; return fl(...) end
    R.Suggest = function(...) calls.suggest = calls.suggest + 1; return sug(...) end
    _G.TorporSimCharDB = { shopping = { lines = { { id = 1, need = 2 }, { id = 2, need = 1 }, { id = 3, need = 4 } } } }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end, GetContainerNumFreeSlots = function() return 0 end,
        GetContainerItemInfo = function(_, s) return { itemID = 10 + s, stackCount = 1 } end }
    local function open() B.ToDoData() end
    open()
    eq(calls.advice, 3, "advice once per shopping line"); eq(calls.flips, 1); eq(calls.suggest, 2, "one price per bag item")
    open(); open()
    eq(calls.advice, 3, "a second open reuses the scan's advice"); eq(calls.flips, 1); eq(calls.suggest, 2)
    scanAt = 2; open()
    eq(calls.advice, 6, "a new scan: computed again, once"); eq(calls.flips, 2); eq(calls.suggest, 4)
    R.BuyAdvice, R.FlipsText, R.Suggest = adv, fl, sug
    _G.C_Container = nil
end

function T.test_bank_icon_without_the_item_cache()
    local B, ns = load()
    _G.GetItemInfo = function() return nil end -- not in the client's cache (the bank was not opened this session)
    _G.C_Item = { GetItemIconByID = function(id) return id == 7 and "icon7" or nil end, RequestLoadItemDataByID = function(id) B.requested = id end }
    local f = B.Facts(7, B.Context())
    eq(f.icon, "icon7", "GetItemIconByID needs no cache")
    _G.C_Item = nil
end

-- F055: characters with letters expiring within 72 h are the first jobs (one per character, soonest first)
function T.test_f055_mail_expiry_jobs_first()
    local B, ns = load()
    assert(loadfile(Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
    local now = 1000000
    local jobs = B.MailJobs({ { key = "Alt-R", name = "Alt", n = 2, soon = now + 5 * 3600 }, { key = "Me-R", name = "Me", n = 1, soon = now + 2 * 86400, mine = true } }, now)
    eq(#jobs, 2)
    eq(jobs[1].text, "Mail on Alt expires in 5 h: 2 letters"); assert(jobs[1].sub:find("Log in on Alt", 1, true), jobs[1].sub)
    eq(jobs[2].text, "Your mail expires in 2 d 0 h: 1 letter"); assert(jobs[2].sub:find("mailbox", 1, true), jobs[2].sub)
    assert(jobs[1].icon and jobs[1].icon:find("Letter"), "letter icon")
    eq(#B.MailJobs({}, now), 0)
    -- B.Jobs puts them before every other job
    ns.Chars = { ExpiringMail = function() return { { key = "Alt-R", name = "Alt", n = 1, soon = now + 3600 } } end, Left = function() return "1 h" end }
    _G.time = function() return now end
    local all = B.Jobs()
    eq(all[1].text, "Mail on Alt expires in 1 h: 1 letter")
    _G.time = nil
end

---------------------------------------------------------------- F085: disposition tint, low space, gathering dust, Open, category deposit
-- a fake bag: bag 0 holds the slots given ({id, n, hasLoot, quest}); bag 1 is a soul bag (family 256: never counted as room)
local function fakeBags(slots, free)
    local used = {}
    _G.C_Container = {
        GetContainerNumSlots = function(b) if b == 0 then return #slots + (free or 0) elseif b == 1 then return 4 end return 0 end,
        GetContainerNumFreeSlots = function(b) if b == 0 then return free or 0, 0 elseif b == 1 then return 4, 256 end return 0, 0 end,
        GetContainerItemInfo = function(b, s)
            local x = b == 0 and slots[s]
            if x and x.id then return { itemID = x.id, stackCount = x.n or 1, hasLoot = x.hasLoot or false, isLocked = x.locked or false, isBound = false } end
        end,
        GetContainerItemQuestInfo = function(b, s) local x = b == 0 and slots[s]; return { isQuestItem = x and x.quest or false } end,
        UseContainerItem = function(b, s) used[#used + 1] = b .. ":" .. s end,
    }
    return used
end

local function withTooltip(ns) assert(loadfile(Mock.addon_dir .. "/Tooltip.lua"))("TorporSim", ns) end -- its lockbox list

function T.test_f085_tint_space_and_dust()
    local B, ns = load()
    withTooltip(ns)
    local function hex(c) return c and string.format("%02X%02X%02X", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end
    eq(hex(B.TintFor({ vendorBetter = true, vendorTotal = 5 })), "F0B938", "to sell: gold")
    eq(hex(B.TintFor({ price = 300, net = 280 })), "F0B938", "auction: gold")
    eq(hex(B.TintFor({ wait = true, price = 3 })), "FF9F1C", "wait: orange")
    eq(hex(B.TintFor({ kind = "kept" })), "3FA7FF", "keep: blue")
    eq(B.TintFor({ quest = true }), nil, "quest items keep the game's own look")
    eq(B.TintFor({}), nil, "nothing to do: no tint")
    eq(hex(B.TintFor({ kind = "hide", stale = true })), "9AA0AD", "gathering dust: grey")
    eq(B.Section({ stale = true }), "dust"); eq(B.Section({ kind = "kept", stale = true }), "keep", "a kept item is never dust")
    eq(B.Section({ quest = true, stale = true }), "quest")
    eq(B.Section({ id = 6948, kind = "hide", stale = true }), nil, "the Hearthstone is never gathering dust")
    eq(B.Section({ id = 2901, kind = "hide", stale = true }), nil, "a profession tool is never gathering dust")
    -- low space: under 10 % free is low, 0 is full; no bags: nothing
    eq(B.SpaceLevel(0, 80), "full"); eq(B.SpaceLevel(7, 80), "low"); eq(B.SpaceLevel(8, 80), nil); eq(B.SpaceLevel(0, 0), nil)
    -- first seen: kept while carried, dropped when gone; an empty scan (bags not loaded yet) never drops anything
    local seen = {}
    B.Seen(seen, { 5, 6 }, 1000); B.Seen(seen, { 6, 6 }, 2000)
    eq(seen[5], nil, "gone: forgotten"); eq(seen[6], 1000, "carried: first seen kept")
    B.Seen(seen, {}, 3000); eq(seen[6], 1000, "empty scan drops nothing")
    eq(B.Stale(1000, 1000 + 14 * 86400), true); eq(B.Stale(1000, 1000 + 14 * 86400 - 1), false); eq(B.Stale(nil, 5), false)
    -- the to-do: a dusty item gets its own section, after Keep
    local secs = B.ToDo({ { id = 9, n = 2 } }, function() return { id = 9, kind = "hide", stale = true, vendorTotal = 30 } end)
    eq(secs.dust.count, 1); eq(B.SECTIONS[#B.SECTIONS][1], "dust")
    -- live: the bag scan counts only plain bags as room, remembers first seen, flags openables (never a lockbox)
    _G.TorporSimCharDB = { butler = { seen = { [9] = 1 } } }
    _G.time = function() return 1 + 15 * 86400 end
    fakeBags({ { id = 9 }, { id = 5523, hasLoot = true, n = 2 }, { id = 4632, hasLoot = true } }, 1)
    local entries, extra, free, total = B.ReadBags()
    eq(#entries, 3); eq(free, 1, "the soul bag is no room"); eq(total, 4)
    eq(extra[5523].open, true, "a clam opens"); eq(extra[4632].open, nil, "a lockbox may be locked: never offered")
    eq(extra[9].since, 1, "first seen"); assert(_G.TorporSimCharDB.butler.seen[5523], "new item: seen now")
    -- the bag jobs: full / nearly full warning first, then Open
    local jobs = B.BagJobs(0, 40, { { id = 5523, n = 2, name = "Clam" } })
    assert(jobs[1].text:find("bags are full"), jobs[1].text); assert(jobs[2].text:find("Open 2 items", 1, true), jobs[2].text)
    eq(jobs[2].btn, "Open next")
    jobs = B.BagJobs(3, 40, {}); assert(jobs[1].text:find("3 slots free", 1, true), jobs[1].text); eq(#jobs, 1)
    eq(#B.BagJobs(20, 40, {}), 0, "room and nothing to open: no job")
    _G.time, _G.C_Container = nil, nil
end

function T.test_f085_open_next_one_per_click_never_where_a_use_sells()
    local B, ns = load()
    withTooltip(ns)
    local used = fakeBags({ { id = 4632, hasLoot = true }, { id = 5523, hasLoot = true, locked = true }, { id = 5524, hasLoot = true }, { id = 5525, hasLoot = true } })
    eq(B.OpenNext(), true); eq(#used, 1, "one open per click"); eq(used[1], "0:3", "skips the lockbox and the locked slot")
    ns.Transfer = { atBank = true }
    eq(B.OpenNext(), false, "at the bank a use deposits"); eq(#used, 1)
    ns.Transfer = { atMail = true }; eq(B.OpenNext(), false, "at the mailbox a use attaches")
    ns.Transfer = nil
    _G.MerchantFrame = { IsShown = function() return true end }
    eq(B.OpenNext(), false, "at a merchant a use sells"); _G.MerchantFrame = nil
    _G.InCombatLockdown = function() return true end
    eq(B.OpenNext(), false, "never in combat"); _G.InCombatLockdown = nil
    eq(#used, 1)
    _G.C_Container = nil
end

function T.test_f085_category_deposit_one_move_per_event()
    local B, ns = load()
    -- pure plan: only the group's stacks, never the Hearthstone; Ctrl keeps the biggest stack of each id
    local stacks = { { bag = 0, slot = 1, id = 1, count = 5 }, { bag = 0, slot = 2, id = 1, count = 20 }, { bag = 0, slot = 3, id = 2, count = 1 },
        { bag = 0, slot = 4, id = 6948, count = 1 }, { bag = 0, slot = 5, id = 3, count = 1 } }
    local sec = { [1] = "auction", [2] = "auction", [6948] = "auction", [3] = "keep" }
    local function sof(id) return sec[id] end
    local p = B.DepositPlan(stacks, sof, "auction")
    eq(#p, 3, "two linen stacks and the cloth, no Hearthstone, not the kept item")
    p = B.DepositPlan(stacks, sof, "auction", true)
    eq(#p, 1, "keep one: the 20 stack of id 1 and the single id 2 stay"); eq(p[1].slot, 1)
    eq(#B.DepositPlan({ { bag = 0, slot = 1, id = 2901, count = 1 }, { bag = 0, slot = 2, id = 6256, count = 1 } }, function() return "sell" end, "sell"), 0,
        "profession tools (Mining Pick, Fishing Pole) never go in the bank (spec bank-transfer 4.1)")
    assert(B.DEPOSIT.auction and B.DEPOSIT.dust and not B.DEPOSIT.quest and not B.DEPOSIT.keep, "quest and keep groups have no arrow")
    -- live: one UseContainerItem from the click, the next on the following bag event, re-read each time
    local slots = { { id = 6 }, { id = 6, n = 3 }, { id = 17030 } }
    local used = fakeBags(slots)
    _G.GetItemInfo = function(id) if id == 6 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i6", 12, 15, 0, 0 end if id == 17030 then return "Ankh", nil, 1, 1, 0, nil, nil, nil, "", "ia", 10, 7, 0, 0 end end
    B.cache = {}
    eq(B.Deposit("sell"), false, "bank closed: nothing moves"); eq(#used, 0)
    ns.Transfer = { atBank = true }
    eq(B.Deposit("sell"), true); eq(#used, 1); eq(used[1], "0:1")
    eq(B.Deposit("sell"), false, "a second run waits for the first"); eq(#used, 1)
    slots[1].locked = true; B.Step(); eq(#used, 1, "locked: wait for the server")
    slots[1] = {}; B.Step(); eq(#used, 2, "landed: next stack"); eq(used[2], "0:2")
    eq(B.MoveText("sell"), "1 of 2")
    slots[2] = {}; B.Step(); eq(B.move, nil, "done"); eq(#used, 2, "the Ankh (keep) stays")
    -- the bank full: the stack is still there after the move -> stop, name it
    slots[1], slots[2] = { id = 6 }, { id = 6 }
    local said, realPrint = nil, _G.print
    _G.print = function(m) said = m end
    B.Deposit("sell"); B.Step()
    eq(B.move, nil, "bank full ends the run"); assert(said and said:find("Rat Tail", 1, true), tostring(said))
    -- closing the bank or combat ends it
    slots[1] = { id = 6 }
    B.Deposit("sell"); B.OnMoveEvent("BANKFRAME_CLOSED"); eq(B.move, nil, "bank closed")
    local n = #used; B.Step(); eq(#used, n, "nothing after the end")
    _G.print = realPrint
    ns.Transfer, _G.C_Container, _G.GetItemInfo = nil, nil, nil
end

-- F182: the downtime opener (opt-in; one item per tick; never in combat, encounters or a held downtime; never a lockbox; free space first)
function T.test_f182_downtime_opener()
    local B, ns = load()
    withTooltip(ns)
    local down, enc, setting = true, false, false
    ns.Governor = { Downtime = function() return down end, Encounter = function() return enc end }
    ns.Settings = { Get = function(k) if k == "autoOpen" then return setting end end }
    local used = fakeBags({ { id = 4632, hasLoot = true }, { id = 5524, hasLoot = true }, { id = 5525, hasLoot = true } }, 2)
    local ok, why = B.AutoOpenStep()
    eq(ok, false, "off by default: nothing opens"); eq(#used, 0); eq(why, "off")
    setting = true
    ok = B.AutoOpenStep(); eq(ok, true); eq(#used, 1, "one item per tick"); eq(used[1], "0:2", "skips the lockbox")
    down = false; ok, why = B.AutoOpenStep(); eq(ok, false, "only in downtime"); eq(why, "busy"); eq(#used, 1)
    down = true; enc = true; eq(B.AutoOpenStep(), false, "never in an encounter"); enc = false
    _G.InCombatLockdown = function() return true end
    eq(B.AutoOpenStep(), false, "never in combat"); _G.InCombatLockdown = nil
    ns.Transfer = { atBank = true }; eq(B.AutoOpenStep(), false, "a use at the bank deposits"); ns.Transfer = nil
    eq(#used, 1)
    -- no free slot: the loot would not fit
    used = fakeBags({ { id = 5524, hasLoot = true } }, 0)
    ok, why = B.AutoOpenStep(); eq(ok, false); eq(why, "full"); eq(#used, 0)
    -- only a lockbox left: nothing to open
    used = fakeBags({ { id = 4632, hasLoot = true } }, 3)
    ok, why = B.AutoOpenStep(); eq(ok, false); eq(why, "none"); eq(#used, 0)
    -- the bag event schedules one step a moment later; the next event follows the bags changing
    used = fakeBags({ { id = 5524, hasLoot = true }, { id = 5525, hasLoot = true } }, 2)
    local timers = {}
    _G.C_Timer = { After = function(_, f) timers[#timers + 1] = f end }
    B.OnBagEvent(); B.OnBagEvent(); eq(#timers, 1, "one pending step, not one per event")
    timers[1](); eq(#used, 1)
    -- a refused use (a protected call) switches the opener off for the session and says so once
    _G.C_Container.UseContainerItem = function() error("ADDON_ACTION_FORBIDDEN") end
    B.autoBlocked = nil
    eq(B.AutoOpenStep(), false); eq(B.autoBlocked, true, "falls back to the Open next button")
    local _, w = B.AutoOpenStep(); eq(w, "blocked")
    _G.C_Timer, _G.C_Container = nil, nil
end

-- review fix: a refused protected call is not a Lua error; a stack that never changes after our use blocks the opener (no popup spam)
function T.test_f182_no_progress_watchdog()
    local B, ns = load()
    withTooltip(ns)
    ns.Governor = { Downtime = function() return true end, Encounter = function() return false end }
    ns.Settings = { Get = function(k) if k == "autoOpen" then return true end end }
    local used = fakeBags({ { id = 5524, hasLoot = true, n = 3 } }, 2)
    eq(B.AutoOpenStep(), true); eq(#used, 1)
    eq(B.AutoOpenStep(), true, "one more try: the server may be slow"); eq(#used, 2)
    local ok, why = B.AutoOpenStep()
    eq(ok, false); eq(why, "blocked", "same untouched stack twice: the client refuses the use"); eq(#used, 2); eq(B.autoBlocked, true)
    _G.C_Container = nil
end

function T.test_f182_opener_tools_and_privacy()
    local B, ns = load()
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local TL = ns.Tools
    local store = {}
    ns.Settings = { Get = function(k) return store[k] end, Set = function(k, v) store[k] = v end }
    ns.Governor = { Downtime = function() return true end, Encounter = function() return false end }
    B.RegisterTools()
    fakeBags({ { id = 5524, hasLoot = true } }, 2)
    eq(TL.reg["butler.opener_status"].kind, "read"); eq(TL.reg["butler.set_opener"].kind, "action")
    local r = TL.Call("butler.opener_status", {})
    assert(r.ok, tostring(r.err)); eq(r.r.on, false); eq(r.r.waiting, 1); eq(r.r.free, 2)
    for k in pairs(r.r) do assert(({ on = 1, waiting = 1, free = 1, downtime = 1, blocked = 1 })[k], "no private field: " .. k) end
    r = TL.Call("butler.set_opener", { on = true }); assert(r.ok, tostring(r.err)); eq(store.autoOpen, true)
    ns.Settings.Get = nil
    _G.C_Container = nil
end

function T.test_f085_john_tools()
    local B, ns = load()
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local TL = ns.Tools
    eq(B.RegisterTools(), true); eq(B.RegisterTools(), false, "once")
    fakeBags({ { id = 5523, hasLoot = true } }, 0)
    local r = TL.Call("butler.bag_status", {})
    assert(r.ok, tostring(r.err)); eq(r.r.free, 0); eq(r.r.space, "full"); eq(r.r.open, 1)
    r = TL.Call("butler.prepare_open", {})
    assert(r.ok, tostring(r.err)); eq(TL.Prepared()[1].label, "Open next (1)")
    r = TL.Call("butler.prepare_deposit", { group = "sell" })
    eq(r.ok, false, "not at the bank: no button")
    ns.Transfer = { atBank = true }
    r = TL.Call("butler.prepare_deposit", { group = "sell", keep_one = true })
    assert(r.ok, tostring(r.err))
    eq(TL.Call("butler.prepare_deposit", { group = "quest" }).ok, false, "quest items never go to the bank")
    eq(TL.reg["butler.prepare_open"].kind, "prepare", "opening is a click, never run by John")
    ns.Transfer, _G.C_Container = nil, nil
end

-- F171: consumable supply forecast (usage per hour from bag-count decreases, hours / runs left, low flag, John tool)
function T.test_f171_supply_forecast()
    local B = load()
    eq(B.SupplyCategory(0, 5, "Tough Jerky"), "food"); eq(B.SupplyCategory(0, 5, "Refreshing Spring Water"), "water")
    eq(B.SupplyCategory(0, 1, "Healing Potion"), "potion"); eq(B.SupplyCategory(0, 3, "Flask of Titans"), "flask")
    eq(B.SupplyCategory(0, 7, "Linen Bandage"), "bandage"); eq(B.SupplyCategory(5, 0, "Ankh"), "reagent"); eq(B.SupplyCategory(6, 2, "Arrow"), "ammo")
    eq(B.SupplyCategory(2, 1, "Sword"), nil, "a weapon is no supply"); eq(B.SupplyCategory(nil, nil, "?"), nil)
    local st = {}
    local cats = { [10] = "potion", [11] = "food" }
    B.SupplyTick(st, 1000, { [10] = 20, [11] = 40 }, cats, false, false) -- first look: a baseline, no use
    eq(next(st.items[10].ev), nil, "no use yet")
    B.SupplyTick(st, 1000 + 1800, { [10] = 18, [11] = 40 }, cats, false, false) -- half an hour: 2 potions
    B.SupplyTick(st, 1000 + 3600, { [10] = 16, [11] = 38 }, cats, false, false) -- one hour online: 4 potions, 2 food
    local f = B.SupplyForecast(st, 10)
    eq(f.have, 16); assert(math.abs(f.perHour - 4) < 0.01, "4 per hour: " .. tostring(f.perHour)); assert(math.abs(f.hours - 4) < 0.01, tostring(f.hours))
    eq(f.low, false); eq(B.SupplyForecast(st, 11).hours, 19, "38 food at 2 an hour")
    -- more stock: no use is recorded when the bags gain, or while a bank / merchant / mailbox is open (a move, not a use)
    B.SupplyTick(st, 1000 + 3700, { [10] = 30 }, cats, false, false)
    B.SupplyTick(st, 1000 + 3800, { [10] = 5 }, cats, true, false)
    eq(B.SupplyForecast(st, 10).have, 5); assert(math.abs(B.SupplyForecast(st, 10).perHour - 4 * 3600 / 3800) < 0.5, "banked 25 not counted")
    -- offline time is not counted: a day away adds at most an hour of clock
    local c0 = st.clock
    B.SupplyTick(st, 1000 + 3800 + 86400, { [10] = 5 }, cats, false, false)
    assert(st.clock - c0 <= 3600, "gap capped")
    -- low: under 2 hours left; nothing left is low too
    local s2 = {}
    B.SupplyTick(s2, 0, { [10] = 3 }, cats, false, false); B.SupplyTick(s2, 3600, { [10] = 1 }, cats, false, false)
    eq(B.SupplyForecast(s2, 10).low, true, "1 left at 2 an hour is low"); B.SupplyTick(s2, 3700, { [10] = 0 }, cats, false, false)
    local z = B.SupplyForecast(s2, 10); eq(z.have, 0); eq(z.hours, 0); eq(z.low, true)
    -- too little time watched: no rate, so no hours, but few in the bags is still low
    local s3 = {}
    B.SupplyTick(s3, 0, { [10] = 4, [11] = 90 }, cats, false, false); B.SupplyTick(s3, 60, { [10] = 4, [11] = 90 }, cats, false, false)
    eq(B.SupplyForecast(s3, 10).hours, nil); eq(B.SupplyForecast(s3, 10).low, true, "4 potions, unknown rate"); eq(B.SupplyForecast(s3, 11).low, false)
    -- runs: uses made in an instance divided by the runs started
    local s4 = {}
    B.SupplyTick(s4, 0, { [10] = 20 }, cats, false, false)
    B.SupplyNoteRun(s4, 0); B.SupplyTick(s4, 1800, { [10] = 17 }, cats, false, true)
    B.SupplyNoteRun(s4, 1800); B.SupplyTick(s4, 3600, { [10] = 14 }, cats, false, true)
    local r = B.SupplyForecast(s4, 10); eq(r.runs, 4, "14 left at 3 a run: 4 runs")
    eq(B.SupplyText(r), "~2.3 hours / 4 runs left")
    eq(B.SupplyText({ hours = 0.5, have = 1 }), "~30 min left"); eq(B.SupplyText({ have = 3 }), "3 left, usage not seen yet")
    -- bounded: many items and events
    local s5 = {}
    for i = 1, 200 do B.SupplyTick(s5, i * 60, { [i] = 5, [1000] = 100 - i % 90 }, setmetatable({}, { __index = function() return "food" end }), false, false) end
    local n = 0; for _ in pairs(s5.items) do n = n + 1 end
    assert(n <= B.SUPPLY_ITEMS, "items bounded: " .. n)
    for _, it in pairs(s5.items) do assert(#it.ev <= B.SUPPLY_EVENTS) end
    -- the sorted list: lowest hours first, low flag, never an item with no use and plenty
    local list = B.SupplyList(st)
    assert(list[1].id == 10 or list[1].id == 11)
end

function T.test_f171_supply_read_and_tool()
    local B, ns = load()
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local TL = ns.Tools
    _G.TorporSimCharDB = nil
    local n = 20
    _G.GetItemInfo = function(id)
        if id == 118 then return "Healing Potion", nil, 1, 1, 0, nil, nil, nil, "", "i118", 5, 0, 1, 0 end
        if id == 6 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i6", 12, 15, 0, 0 end
    end
    local clock = 5000
    _G.time = function() return clock end
    fakeBags({ { id = 118, n = n }, { id = 6, n = 3 } }, 0)
    B.SupplyRead()
    clock = clock + 3600; n = 16
    _G.C_Container.GetContainerItemInfo = (function(f) return function(b, s) local d = f(b, s); if d and d.itemID == 118 then d.stackCount = n end return d end end)(_G.C_Container.GetContainerItemInfo)
    B.SupplyRead()
    local st = B.SupplyState()
    assert(st.items[118] and not st.items[6], "only supplies are tracked")
    local f = B.SupplyForecast(st, 118); assert(math.abs(f.perHour - 4) < 0.01, tostring(f.perHour))
    eq(B.RegisterTools(), true)
    local r = TL.Call("butler.supply_forecast", {})
    assert(r.ok, tostring(r.err)); eq(r.r.low, 0); eq(r.r.items, nil, "no item ids, counts or hours go back to the server")
    for k in pairs(r.r) do assert(k == "low" or k == "cats", "unexpected key " .. k) end
    eq(#r.r.cats, 0, "nothing low: no category named")
    -- a low potion supply names only its category
    n = 1; clock = clock + 60; B.SupplyRead()
    r = TL.Call("butler.supply_forecast", {}); assert(r.ok); eq(r.r.low, 1); eq(r.r.cats[1], "potion"); eq(r.r.items, nil)
    n = 16
    eq(TL.reg["butler.supply_forecast"].kind, "read", "read-only")
    -- the saved list holds item ids and counts only (local), nothing about gold or other characters
    for k in pairs(_G.TorporSimCharDB.butler.supply) do assert(k == "items" or k == "cat" or k == "runs" or k == "clock" or k == "last" or k == "runT", "unexpected saved key " .. k) end
    _G.C_Container, _G.GetItemInfo, _G.time = nil, nil, nil
end

function T.test_f171_failed_read_skips_tick_and_run_debounce_and_text()
    local B = load()
    _G.TorporSimCharDB = nil
    _G.GetItemInfo = function(id) if id == 118 then return "Healing Potion", nil, 1, 1, 0, nil, nil, nil, "", "i118", 5, 0, 1, 0 end end
    local clock = 100
    _G.time = function() return clock end
    local slots = { { id = 118, n = 20 } }
    fakeBags(slots, 0)
    B.SupplyRead()
    eq(B.SupplyState().items[118].n, 20)
    local function untouched(why)
        clock = clock + 60; B.SupplyRead()
        local it = B.SupplyState().items[118]
        eq(it.n, 20, why); eq(#it.ev, 0, why .. ": no use recorded")
    end
    local cc = _G.C_Container
    _G.C_Container = nil; untouched("no container API")
    _G.C_Container = { GetContainerNumSlots = function() return 0 end, GetContainerItemInfo = function() end }; untouched("0 slots read")
    _G.C_Container = cc
    local keep = cc.GetContainerItemInfo
    cc.GetContainerItemInfo = nil; untouched("no item call")
    cc.GetContainerItemInfo = keep
    -- an item whose data has not loaded yet: the read is partial
    slots[2] = { id = 777, n = 1 }
    local ns2 = cc.GetContainerNumSlots
    cc.GetContainerNumSlots = function(b) if b == 0 then return 2 end return ns2(b) end
    slots[1] = nil
    clock = clock + 60; B.SupplyRead(); eq(B.SupplyState().items[118].n, 20, "partial read keeps the count")
    -- run stamps: a reload inside the same instance is not a new run
    local st = B.SupplyState()
    B.SupplyNoteRun(st, 1000); B.SupplyNoteRun(st, 1100); eq(#st.runs, 1, "re-entry within 10 minutes")
    B.SupplyNoteRun(st, 1000 + 601); eq(#st.runs, 2)
    -- text
    eq(B.SupplyText({ have = 3e9 }), "3000000000 left, usage not seen yet")
    assert(not B.SupplyText({ hours = 59.7 / 60, have = 1 }):find("60 min"), B.SupplyText({ hours = 59.7 / 60, have = 1 }))
    eq(B.SupplyText({ hours = 30 / 60, have = 1 }), "~30 min left")
    _G.C_Container, _G.GetItemInfo, _G.time = nil, nil, nil
end

-- F383: the rule chain (order, off, reset, undo; gear-set and quest locked on) and what John learns from your choices
local function chainDB() _G.TorporSimDB = { john = {} }; return _G.TorporSimDB.john end
function T.test_f383_default_chain_keeps_todays_verdicts()
    local B = load(); chainDB()
    eq(B.Categorize({ upgrade = true, vendorBetter = true, vendorTotal = 5 }), "look", "upgrade before vendor")
    eq(B.Categorize({ kind = "hide", price = 5 }), nil, "soulbound: nothing to do")
    eq(B.Categorize({ gearSet = "Tank", vendorBetter = true, vendorTotal = 5 }), "keep", "an item in a gear set is kept")
    eq(B.Categorize({ quest = true, gearSet = "Tank" }), "keep", "gear set comes first by default")
    eq(B.RuleMove("quest", -1), false, "gear set and quest are pinned first")
    eq(B.Categorize({ quest = true, gearSet = "Tank" }), "keep", "still the gear set")
end
function T.test_f383_rule_order_moves_verdict()
    local B = load(); chainDB()
    local f = { upgrade = true, vendorBetter = true, vendorTotal = 5 }
    eq(B.Categorize(f), "look")
    assert(B.RuleMove("upgrade", 99), "moved")
    eq(B.Categorize(f), "sell", "upgrade moved below vendor")
    eq(B.Chain().order[#B.Chain().order], "upgrade")
    eq(B.RuleMove("nonsense", 1), false, "unknown rule")
end
function T.test_f383_rule_off_skips()
    local B = load(); chainDB()
    local f = { upgrade = true, vendorBetter = true, vendorTotal = 5 }
    eq(B.RuleOff("upgrade", true), true)
    eq(B.Categorize(f), "sell", "upgrade rule off")
    eq(B.RuleOff("upgrade", false), true)
    eq(B.Categorize(f), "look", "back on")
end
function T.test_f383_gearset_and_quest_cannot_be_turned_off()
    local B = load(); chainDB()
    eq(B.RuleOff("gearset", true), false); eq(B.RuleOff("quest", true), false)
    eq(B.Chain().off.gearset, nil); eq(B.Chain().off.quest, nil)
    eq(B.RuleMove("quest", 99), false, "the two locked rules do not move"); eq(B.RuleMove("gearset", 99), false)
    _G.TorporSimDB.john.rules = { off = { quest = true, gearset = true } } -- a hand-edited save cannot switch them off either
    eq(B.Categorize({ quest = true }), "quest"); eq(B.Categorize({ gearSet = "X" }), "keep")
end
function T.test_f383_reset_and_undo()
    local B = load(); chainDB()
    local f = { upgrade = true, vendorBetter = true, vendorTotal = 5 }
    eq(B.RuleUndo(), false, "nothing to undo yet")
    B.RuleMove("upgrade", 99); B.RuleOff("wait", true)
    eq(B.RuleUndo(), true); eq(B.Chain().off.wait, nil, "undo the last change: wait is back on")
    eq(B.Categorize(f), "sell", "the first move stays")
    eq(B.RuleReset(), true); eq(B.Categorize(f), "look", "reset: default order")
    eq(B.RuleUndo(), true); eq(B.Categorize(f), "sell", "undo the reset")
    eq(B.RuleUndo(), false, "one step only")
end
function T.test_f383_chain_survives_a_damaged_save()
    local B = load(); local j = chainDB()
    j.rules = { order = { "vendor", "vendor", "bogus", 7 }, off = "x", undo = 5 }
    local c = B.Chain()
    local seen, n = {}, 0
    for _, k in ipairs(c.order) do assert(not seen[k], "dup " .. k); seen[k] = true; n = n + 1 end
    eq(n, #B.RULES, "every rule once"); eq(c.order[1], "gearset"); eq(c.order[2], "quest"); eq(c.order[3], "vendor"); eq(c.order[#c.order] ~= "bogus", true)
    eq(B.Categorize({ quest = true }), "quest")
end
function T.test_f383_learn_buyback_keeps()
    local B = load(); local j = chainDB()
    local f = { id = 77, vendorBetter = true, vendorTotal = 5 }
    eq(B.Categorize(f, nil, j.learn), "sell")
    eq(B.LearnBuyback(77), true)
    eq(B.Categorize(f), "keep", "bought back: keep"); eq(B.Verdict(f, tostring):find("bought it back", 1, true) ~= nil, true)
    eq(B.Categorize({ id = 77, quest = true }), "quest", "quest and gear set still go first")
    j.learn.on = false
    eq(B.Categorize(f), "sell", "learning off: nothing applies"); eq(B.LearnBuyback(78), false)
end
function T.test_f383_learn_offers_after_two_hand_sales_never_applies()
    local B = load(); local j = chainDB()
    local f = { id = 5, vendorBetter = true, vendorTotal = 5 }
    eq(B.LearnSold(5), nil, "one sale: no offer")
    local o = B.LearnSold(5)
    assert(o and o.id == 5 and o.kind == "sell", "second sale offers")
    eq(B.Categorize(f), "sell", "not applied")
    eq(B.Categorize({ id = 5, price = 9, net = 9 }), "auction", "the offer changed nothing")
    eq(B.LearnSold(5), nil, "offered once")
    eq(#B.Offers(), 1)
    eq(B.OfferAnswer(5, false), true); eq(#B.Offers(), 0); eq(B.LearnSold(5), nil, "declined: never again")
    -- accepting turns it into a rule
    B.LearnSold(6); B.LearnSold(6)
    eq(B.OfferAnswer(6, true), true)
    eq(B.Categorize({ id = 6, price = 9, net = 9 }), "sell", "accepted: always sell")
    eq(B.Categorize({ id = 6, upgrade = true }), "look", "an upgrade is still looked at")
end
function T.test_f383_learn_mail_offers_a_rule_per_recipient()
    local B = load(); chainDB()
    eq(B.LearnMailed(9, "Cy-Realm"), nil); eq(B.LearnMailed(9, "Dee-Realm"), nil, "different recipients do not add up")
    local o = B.LearnMailed(9, "CY")
    assert(o and o.kind == "mail" and o.to == "cy", "second mail to the same one, name and realm ignoring case: " .. tostring(o and o.to))
    eq(B.Categorize({ id = 9, price = 9, net = 9 }), "auction", "not applied")
    B.OfferAnswer(9, true)
    eq(B.Categorize({ id = 9, price = 9, net = 9 }), "mail"); eq(B.Verdict({ id = 9, price = 9, net = 9, mailTo = "x" }, tostring):find("cy", 1, true) ~= nil, true)
end
function T.test_f383_forget_choice_for_one_item()
    local B = load(); local j = chainDB()
    B.LearnBuyback(3); B.LearnSold(3); B.LearnSold(3)
    B.Forget(3)
    eq(j.learn.kept[3], nil); eq(j.learn.sold[3], nil); eq(j.learn.offered[3], nil); eq(#B.Offers(), 0)
end
function T.test_f383_john_tools()
    local B, ns = load(); chainDB()
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local TL = ns.Tools
    B.RegisterTools()
    local r = TL.Call("butler.rules", {})
    assert(r.ok, tostring(r.err)); eq(r.r.order[1], "gearset"); eq(r.r.locked[1] ~= nil, true)
    r = TL.Call("butler.rule_off", { rule = "quest", off = true }); eq(r.ok, false, "locked rule refused")
    -- changing the chain is a prepared button: the player's click makes the change, John's call alone does not
    r = TL.Call("butler.rule_off", { rule = "wait", off = true }); assert(r.ok, tostring(r.err)); eq(B.Chain().off.wait, nil, "not changed by the call")
    eq(TL.reg["butler.rule_off"].kind, "prepare"); eq(TL.reg["butler.rule_move"].kind, "prepare"); eq(TL.reg["butler.rule_reset"].kind, "prepare")
    eq(TL.Click(1), true); eq(B.Chain().off.wait, true, "the click did")
    r = TL.Call("butler.rule_move", { rule = "unpricedboe", step = -1 }); assert(r.ok, tostring(r.err)); eq(TL.Click(1), true)
    eq(TL.Call("butler.rule_move", { rule = "gearset", step = 1 }).ok, false, "pinned: no button")
    eq(TL.Call("butler.rule_move", { rule = "upgrade", step = -1 }).ok, false, "already first below the pinned two")
    r = TL.Call("butler.rule_undo", {}); assert(r.ok, tostring(r.err))
    r = TL.Call("butler.rule_reset", {}); assert(r.ok, tostring(r.err)); eq(TL.Click(1), true)
    eq(TL.Call("butler.rule_move", { rule = "nope", step = 1 }).ok, false)
    B.LearnSold(4); B.LearnSold(4)
    r = TL.Call("butler.offers", {}); assert(r.ok, tostring(r.err)); eq(#r.r.offers, 1); eq(r.r.offers[1].id, 4)
    eq(TL.Call("butler.accept_offer", {}).ok, false, "John never accepts for you: no such tool")
    eq(TL.reg["butler.accept_offer"], nil)
end

function T.test_f383_hand_mail_learns_on_success_only()
    local B = load(); chainDB()
    B.OnSendMail("Cy-Realm", { 9, 9, 10 }); B.OnMailSent()
    B.OnSendMail("Cy-Realm", { 9 }); B.OnMailFailed()
    eq(#B.Offers(), 0, "a failed letter is not a choice")
    B.OnSendMail("Cy-Realm", { 9 }); B.OnMailSent()
    eq(#B.Offers(), 1, "second letter to the same character"); eq(B.Offers()[1].id, 9)
    B.OnMailSent(); eq(#B.Offers(), 1, "nothing pending: nothing counted")
    B.OnSendMail("", { 11 }); B.OnMailSent(); B.OnSendMail("Cy-Realm", nil); B.OnMailSent()
end
function T.test_f383_offers_show_as_jobs_with_two_answers()
    local B = load(); chainDB()
    B.LearnSold(5); B.LearnSold(5)
    local jobs = B.OfferJobs(function(id) return "Linen" end)
    eq(#jobs, 2, "a question row and a no-thanks row"); assert(jobs[1].text:find("Linen", 1, true)); eq(jobs[1].btn ~= nil, true)
    jobs[1].onBtn(); eq(#B.Offers(), 0); eq(B.LearnedOf(5), "sell", "only the player's click makes it a rule")
end
function T.test_f383_rule_rows()
    local B = load(); chainDB()
    local rows = B.RuleRows()
    eq(#rows, #B.RULES + 3, "one row per rule, undo, learning, forget")
    eq(rows[1].btn, nil, "pinned"); eq(rows[2].btn, nil, "pinned"); eq(rows[3].btn, nil, "first movable rule cannot go up"); eq(rows[4].btn ~= nil, true)
    rows[3].onRow(); eq(B.Chain().off[B.Chain().order[3]], true, "clicking the row turns the rule off")
    rows = B.RuleRows(); assert(rows[3].sub:find("off", 1, true))
    B.forgetAsk = true; B.PageHidden(); eq(B.forgetAsk, nil, "closing the page drops a half-made forget")
    rows[1].onRow(); eq(B.Chain().off.gearset, nil, "locked")
end

function T.test_f383_learned_sell_yields_to_keep_list_and_plans()
    local B = load(); local j = chainDB()
    B.LearnSold(5); B.LearnSold(5); B.OfferAnswer(5, true)
    eq(B.Categorize({ id = 5, kind = "kept", vendorBetter = true, vendorTotal = 5 }), "keep", "Keep list / plan item wins over always sell")
    eq(B.Categorize({ id = 5, kind = "notnow", vendorBetter = true, vendorTotal = 5 }), "keep", "vendor food too")
    eq(B.Categorize({ id = 5, kind = "hide" }), nil, "soulbound: never")
    B.LearnMailed(6, "cy"); B.LearnMailed(6, "cy"); B.OfferAnswer(6, true)
    eq(B.Categorize({ id = 6, kind = "kept" }), "keep", "mail rule yields to Keep too")
    B.LearnBuyback(7)
    eq(B.Categorize({ id = 7, kind = "hide" }), nil, "learned keep does not touch a soulbound item either")
end
function T.test_f383_learn_tables_are_capped_and_pruned()
    local B = load(); local j = chainDB()
    for id = 1, B.LEARN_CAP + 50 do B.LearnBuyback(id) end
    local n = 0; for _ in pairs(j.learn.kept) do n = n + 1 end
    eq(n, B.LEARN_CAP, "capped"); eq(j.learn.kept[1], nil, "the oldest went first"); eq(j.learn.kept[B.LEARN_CAP + 50], true)
    for id = 1, B.LEARN_CAP + 50 do B.LearnSold(10000 + id) end
    n = 0; for _ in pairs(j.learn.sold) do n = n + 1 end
    eq(n <= B.LEARN_CAP, true, "sold tally capped")
    B.LearnSold(5); B.LearnSold(5)
    eq(j.learn.sold[5], nil, "tally dropped once the offer is made"); B.LearnSold(5); eq(j.learn.sold[5], nil, "and not restarted")
    B.LearnMailed(6, "a"); B.LearnMailed(6, "a"); eq(j.learn.mailed[6], nil, "mail tally dropped after the offer")
    for i = 1, 20 do B.LearnMailed(7, "name" .. i) end
    local c = 0; for _ in pairs(j.learn.mailed[7]) do c = c + 1 end
    eq(c <= 5, true, "recipients per item capped")
    B.LearnMailed(8, string.rep("x", 200)); for k in pairs(j.learn.mailed[8]) do eq(#k <= 24, true, "name length") end
end
function T.test_f383_forget_all_and_learning_toggle_tools()
    local B, ns = load(); local j = chainDB()
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local TL = ns.Tools; B.RegisterTools()
    B.LearnBuyback(3); B.LearnBuyback(4)
    local r = TL.Call("butler.learning_off", { off = true }); assert(r.ok, tostring(r.err)); eq(B.LearnOn(), false)
    eq(B.LearnedOf(3), nil, "off: nothing applies")
    TL.Call("butler.learning_off", { off = false }); eq(B.LearnOn(), true)
    r = TL.Call("butler.forget", { item = 3 }); assert(r.ok, tostring(r.err)); eq(B.LearnedOf(3), nil); eq(B.LearnedOf(4), "keep")
    B.ForgetAll(); eq(B.LearnedOf(4), nil)
end
function T.test_f383_unchanged_edits_do_not_save_or_eat_undo()
    local B = load(); chainDB()
    B.RuleMove("upgrade", 99)
    eq(B.RuleOff("wait", false), true, "already on: fine"); eq(B.RuleUndo(), true); eq(B.Categorize({ upgrade = true, vendorBetter = true }), "look", "the undo undid the move, the no-op did not eat it")
    B.RuleMove("wait", 2); B.RuleReset(); eq(B.RuleReset(), true, "already default: fine"); eq(B.RuleUndo(), true, "the no-op did not eat the undo")
end
function T.test_f383_learn_rows()
    local B = load(); chainDB()
    local rows = B.RuleRows()
    local learn, forget
    for _, r in ipairs(rows) do if r.key == "learn" then learn = r elseif r.key == "forget" then forget = r end end
    assert(learn and forget, "learning on/off and forget rows")
    learn.onBtn(); eq(B.LearnOn(), false)
    B.LearnBuyback(1); B.SetLearn(true); B.LearnBuyback(1)
    forget.onBtn(); eq(B.LearnedOf(1), "keep", "first click only asks")
    forget.onBtn(); eq(B.LearnedOf(1), nil, "second click forgets")
end

function T.test_f383_keep_items_never_get_a_sell_verdict_whatever_the_chain()
    local B = load(); chainDB()
    local f = { id = 5, kind = "kept", vendorBetter = true, vendorTotal = 5, price = 9, net = 9, wait = true, boe = true, stale = true }
    eq(B.Section(f), "keep")
    B.RuleOff("kept", true)
    eq(B.Section(f), nil, "kept off: nothing to sell, not even as dust")
    B.RuleOff("kept", false)
    B.RuleMove("kept", 99)
    eq(B.Section(f), nil, "kept moved last: still no sell, auction, wait, look or dust")
    eq(B.Categorize({ id = 6, kind = "notnow", price = 9, net = 9 }), nil)
    eq(B.Section({ id = 7, stale = true }), "dust", "an ordinary stale item is still dust")
end
function T.test_f383_chain_is_read_once_per_pass()
    local B = load(); chainDB()
    local n, real = 0, B.Chain
    B.Chain = function() n = n + 1; return real() end
    B.WithChain(function() for _ = 1, 30 do B.Categorize({ price = 1 }); B.Section({ id = 1 }) end end)
    eq(n, 1, "one read for the whole pass"); B.Categorize({ price = 1 }); eq(n, 2, "outside a pass: a read each")
    B.Chain = real
end
function T.test_f383_offers_hidden_while_learning_off()
    local B = load(); chainDB()
    B.LearnSold(5); B.LearnSold(5)
    eq(#B.OfferJobs(), 2); B.SetLearn(false); eq(#B.OfferJobs(), 0, "off: no question"); B.SetLearn(true); eq(#B.OfferJobs(), 2, "the offer waited")
end
function T.test_f383_mail_offer_tells_you_and_refreshes()
    local B = load(); chainDB()
    local said, real, refreshed = {}, _G.print, 0
    _G.print = function(m) said[#said + 1] = m end
    B.page = { IsVisible = function() return true end, Refresh = function() refreshed = refreshed + 1 end }
    B.OnSendMail("Cy", { 9 }); B.OnMailSent(); eq(#said, 0)
    B.OnSendMail("Cy", { 9 }); B.OnMailSent()
    _G.print = real; B.page = nil
    eq(#said, 1, "one line"); assert(said[1]:find("John", 1, true)); eq(refreshed, 1)
end

-- F181: pre-fill the DELETE popup for items on the junk list; the Delete click stays the player's
local function popupWith(which, cursorId, info)
    local ns
    local B; B, ns = load()
    _G.TorporSimCharDB = { sell = { junk = { [111] = true, [222] = true, [333] = true } } }
    local sellDB = ns.Sell and ns.Sell.AutoDB and ns.Sell.AutoDB()
    sellDB.junk = { [111] = true, [222] = true, [333] = true }
    _G.C_Item = { GetItemInfo = function(x)
        local id = tonumber(x); local i = info[id]
        if i then return "Item " .. id, "item:" .. id, i.q, 50, 1, "Armor", "Mail", 1, "", 1, 100, 4, 0, i.bind end
    end }
    _G.GetCursorInfo = function() if cursorId then return "item", cursorId, "item:" .. cursorId end end
    local pop = { editBox = { text = "", SetText = function(self, t) self.text = t end, GetText = function(self) return self.text end } }
    _G.StaticPopupDialogs = _G.StaticPopupDialogs or {}
    return B, pop, ns
end

function T.test_f181_prefill_only_for_flagged_plain_items()
    local B, pop = popupWith("DELETE_GOOD_ITEM", 111, { [111] = { q = 2, bind = 0 }, [222] = { q = 4, bind = 0 }, [333] = { q = 2, bind = 1 }, [444] = { q = 2, bind = 0 } })
    eq(B.DeletePrefill("DELETE_GOOD_ITEM", pop), true, "flagged green BoE: filled"); eq(pop.editBox.text, "DELETE")
    for _, c in ipairs({ { 222, "epic" }, { 333, "BoP" }, { 444, "not flagged" } }) do
        pop.editBox.text = ""
        _G.GetCursorInfo = function() return "item", c[1] end
        eq(B.DeletePrefill("DELETE_GOOD_ITEM", pop), false, c[2]); eq(pop.editBox.text, "", c[2] .. ": left empty")
    end
    _G.GetCursorInfo = function() return "item", 111 end
    eq(B.DeletePrefill("DELETE_QUEST_ITEM", pop), false, "quest popups never"); eq(B.DeletePrefill("DELETE_GOOD_QUEST_ITEM", pop), false)
    _G.GetCursorInfo = function() return nil end
    eq(B.DeletePrefill("DELETE_GOOD_ITEM", pop), false, "nothing on the cursor")
    _G.GetCursorInfo = function() return "item", 111 end
    B.SetPrefill(false); eq(B.DeletePrefill("DELETE_GOOD_ITEM", pop), false, "switched off")
    _G.GetCursorInfo, _G.C_Item = nil, nil
end

function T.test_f181_hook_fills_but_never_clicks_and_tool()
    local B, pop, ns = popupWith("DELETE_GOOD_ITEM", 111, { [111] = { q = 2, bind = 0 } })
    local accepted = false
    _G.StaticPopupDialogs.DELETE_GOOD_ITEM = { text = "x", button1 = "Delete", OnAccept = function() accepted = true end }
    _G.StaticPopup_Show = function() return pop end
    _G.StaticPopup_Visible = function(w) if w == "DELETE_GOOD_ITEM" then return "StaticPopup1", pop end end
    _G.hooksecurefunc = function(name, fn) local o = _G[name]; _G[name] = function(...) local r = o(...); fn(...); return r end end
    eq(B.HookDelete(), true); eq(B.HookDelete(), false, "once")
    _G.StaticPopup_Show("DELETE_GOOD_ITEM")
    eq(pop.editBox.text, "DELETE", "pre-filled by the hook"); eq(accepted, false, "Blizzard's Accept click is still the player's")
    -- the tool
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    B.toolsDone = false; B.RegisterTools()
    local TL = ns.Tools
    local r = TL.Call("butler.junk_prefill", {}); assert(r.ok, tostring(r.err)); eq(r.r.on, true); eq(r.r.junk, 3)
    r = TL.Call("butler.set_junk_prefill", { on = false }); assert(r.ok, tostring(r.err))
    eq(TL.Call("butler.junk_prefill", {}).r.on, false)
    _G.GetCursorInfo, _G.C_Item = nil, nil
end

---------------------------------------------------------------- F393: disenchanter routing + the disenchant bucket
local function de(extra) -- a green with its disenchant facts; extra overrides
    local f = { id = 50, quality = 2, price = 500, net = 450, vendorTotal = 30, deValue = 600, deSet = true, deMe = true, deKnows = true }
    for k, v in pairs(extra or {}) do f[k] = v end
    return f
end
function T.test_f393_default_verdicts_unchanged_without_a_disenchanter()
    local B = load(); chainDB()
    eq(B.Categorize(de({ deSet = false, deMe = false, deKnows = false })), "auction", "no disenchanter chosen: today's verdict")
    eq(B.Categorize({ id = 1, price = 100, net = 90, vendorTotal = 10 }), "auction")
    eq(B.Categorize({ id = 1, kind = "hide", vendorTotal = 10 }), nil, "soulbound junk stays nothing to do (no unusable flag)")
end
function T.test_f393_disenchanter_mail_vs_disenchant_here()
    local B = load(); chainDB()
    eq(B.Categorize(de()), "disenchant", "I am the disenchanter and it pays: the bucket")
    local s, rule = B.CategorizeWhy(de()); eq(s, "disenchant"); eq(rule, "disenchanter")
    eq(B.Categorize(de({ deMe = false, deTo = "Cy-Realm", mailable = true })), "mail", "another character: mail it to the disenchanter")
    eq(B.MailTo(de({ deMe = false, deTo = "Cy-Realm" })), "Cy-Realm")
    eq(B.Categorize(de({ deMe = false, deTo = "Cy-Realm", mailable = true, bound = true })), "auction", "a bound copy is never mailed (and not disenchanted elsewhere)")
    eq(B.Categorize(de({ deKnows = false })), "auction", "I am the disenchanter but cannot cast it: no bucket")
    eq(B.Categorize(de({ deValue = 449, vendorTotal = 30 })), "auction", "breaking pays less than the auction net")
    eq(B.Categorize(de({ deValue = 450 })), "disenchant", "pays at least as much (>=)")
    eq(B.Categorize(de({ deValue = 600, net = nil, vendorTotal = 700, vendorBetter = true })), "sell", "the vendor pays more than breaking")
    eq(B.Categorize(de({ deNever = true })), "auction", "never-disenchant list (F286) wins")
    eq(B.Categorize(de({ deValue = 1, deBought = true })), "disenchant", "bought to disenchant always goes first")
    eq(B.Categorize(de({ deValue = false, deBought = true })), "disenchant")
    eq(B.Categorize(de({ deValue = false })), "auction", "unpriced parts: not worth it")
end
function T.test_f393_de_skill_cap_2x()
    local B = load(); chainDB()
    local f = de({ deSet = false, deMe = false, deSkillPoint = true, deValue = 300, net = 600, vendorTotal = 40 })
    eq(B.Categorize(f), "disenchant", "green for an Enchanting skill point: 600 <= 2 x 300")
    local s, rule = B.CategorizeWhy(f); eq(rule, "deskill")
    eq(B.Categorize(de({ deSet = false, deMe = false, deSkillPoint = true, deValue = 300, net = 601 })), "auction", "over 2x: sold")
    eq(B.Categorize(de({ deSet = false, deMe = false, deSkillPoint = false, deValue = 300, net = 500 })), "auction", "no skill point to gain")
    eq(B.Categorize(de({ deSet = false, deMe = false, deSkillPoint = true, deValue = 300, net = 500, deNever = true })), "auction")
    B.RuleOff("deskill", true); eq(B.Categorize(f), "auction", "the rule can be turned off")
end
function T.test_f393_soulbound_unusable_vendor_vs_de()
    local B = load(); chainDB()
    local f = { id = 60, kind = "hide", soulboundUnusable = true, quality = 2, vendorTotal = 800, deValue = 500, deKnows = true }
    eq(B.Categorize(f), "sell", "the vendor pays more than breaking it")
    f.vendorTotal = 400; eq(B.Categorize(f), "disenchant", "breaking pays more and I can cast it")
    f.deKnows = false; eq(B.Categorize(f), "look", "cannot disenchant here: look")
    f.deNever = true; f.deKnows = true; eq(B.Categorize(f), "sell", "never-disenchant list: not broken, the vendor pays")
    eq(B.Categorize({ id = 61, kind = "hide", soulboundUnusable = true, vendorTotal = 0 }), nil, "worth nothing: nothing to do")
    eq(B.Categorize({ id = 62, kind = "hide", vendorTotal = 800 }), nil, "soulbound but not proven unusable: never sold")
end
function T.test_f393_keep_list_plan_and_reagent_items_never_routed_whatever_the_chain()
    local B = load(); chainDB()
    local base = { quality = 2, price = 500, net = 450, vendorTotal = 900, deValue = 800, deSet = true, deMe = true, deKnows = true,
        deSkillPoint = true, deBought = true }
    local cases = { { kind = "kept" }, { kind = "notnow" }, { kind = "hide" }, { gearSet = "Tank" }, { quest = true }, { questNeed = { title = "X", more = 1 } },
        { questStart = true }, { upgrade = true }, { reagent = true }, { wanted = true } }
    local function judge(label, unusable)
        for i, extra in ipairs(cases) do
            local f = { soulboundUnusable = unusable and extra.kind ~= "hide" or nil }
            for k, v in pairs(base) do f[k] = v end
            for k, v in pairs(extra) do f[k] = v end
            local s = B.Categorize(f)
            assert(s ~= "disenchant" and s ~= "mail" and s ~= "sell", label .. " case " .. i .. ": " .. tostring(s))
        end
    end
    for _, u in ipairs({ false, true }) do
        B.RuleReset(); judge("default", u)
        for _, k in ipairs({ "disenchanter", "deskill", "soulbound" }) do B.RuleReset(); B.RuleMove(k, -99); judge("moved first " .. k, u) end
        B.RuleReset(); B.RuleOff("kept", true); judge("kept off", u)
        B.RuleOff("kept", false); B.RuleMove("kept", 99); judge("kept last", u)
    end
end
function T.test_f393_facts_from_the_client()
    Mock.reset()
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Level", "Disenchant", "Butler")
    local B = ns.Butler
    _G.TorporSimCharDB = { sell = { keep = { [7] = true } } }
    _G.GetItemInfo = function(id)
        if id == 5 then return "Green Boots", nil, 2, 12, 15, nil, nil, nil, "INVTYPE_FEET", "i5", 30, 4, 2, 1 end
        if id == 7 then return "Kept Boots", nil, 2, 12, 15, nil, nil, nil, "INVTYPE_FEET", "i7", 30, 4, 2, 1 end
        if id == 8 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i8", 12, 15, 0, 0 end
    end
    local ctx = B.Context()
    ctx.de = { me = true, to = nil, set = true, knows = true, skill = nil, skillOn = true }
    ctx.dePrice = function(id) return ({ [10940] = 100, [10938] = 1000 })[id] end
    local f = B.Facts(5, ctx)
    eq(f.deValue, 420, "green armor 5-15: dust and essence at the AH prices"); eq(f.deSet, true); eq(f.deMe, true); eq(f.deKnows, true)
    eq(B.Facts(8, ctx).deValue, nil, "a white item has no disenchant value")
    ctx.de.skill = 100; eq(B.Facts(5, ctx).deSkillPoint, nil, "skill 100: grey, no skill-up")
    ctx.de.skill = 10; eq(B.Facts(5, ctx).deSkillPoint, true, "a green at Enchanting 10")
    ctx.de.skillOn = false; eq(B.Facts(5, ctx).deSkillPoint, nil, "the setting is off")
    _G.TorporSimDB = { de = { never = { [5] = true } } }; eq(B.Facts(5, ctx).deNever, true)
    -- soulbound and proven unusable (the item table knows it and the class cannot ever wear it) -> the flag; the Keep list never
    _G.TorporSimDB = nil
    ns.ItemData = { "5;feet;12;plate;WARRIOR;sta=1;x" }
    eq(B.Facts(5, ctx, { bound = true }).soulboundUnusable, true, "a shaman cannot wear plate (known item, no entry for the class)")
    eq(B.Facts(7, ctx, { bound = true }).soulboundUnusable, nil, "the Keep list wins")
    eq(B.Facts(5, ctx, { bound = true, quest = true }).soulboundUnusable, nil)
    eq(B.Facts(5, ctx).soulboundUnusable, nil, "not soulbound")
end
function T.test_f393_bucket_is_a_section_and_rows()
    local B = load(); chainDB()
    local secs = B.ToDo({ { id = 1, n = 2 } }, function() return de() end)
    eq(secs.disenchant.count, 1); eq(secs.disenchant.items[1].n, 2); eq(secs.disenchant.label, "Disenchant")
    local order = {}
    for i, s in ipairs(B.SECTIONS) do order[s[1]] = i end
    assert(order.disenchant and order.disenchant > order.mail and order.disenchant < order.keep)
    eq(B.MarkFor(de()), nil); eq(B.TintFor ~= nil, true)
    eq(B.Deposit ~= nil and B.DEPOSIT.disenchant, nil, "the bucket is never put in the bank")
end
function T.test_f393_verdict_text()
    local B = load(); chainDB()
    local coin = function(c) return tostring(c) .. "c" end
    assert(B.Verdict(de(), coin):find("isenchant", 1, true))
    assert(B.Verdict(de({ deMe = false, deTo = "Cy-Realm", mailable = true }), coin):find("Cy-Realm", 1, true))
    assert(B.Verdict(de({ deSet = false, deMe = false, deSkillPoint = true, deValue = 300, net = 500 }), coin):find("skill", 1, true))
end

function T.test_f393_bucket_scan_and_disenchant_next_is_one_prepared_click()
    Mock.reset()
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Level", "Disenchant", "Butler")
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local B, D, TL = ns.Butler, ns.Disenchant, ns.Tools
    B.RegisterTools()
    local casts = 0
    local slots = { [1] = { itemID = 5, stackCount = 1, isBound = false }, [2] = { itemID = 8, stackCount = 3 }, [3] = { itemID = 5, stackCount = 1, isLocked = true } }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 3 or 0 end, GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemInfo = function(b, sl) return b == 0 and slots[sl] or nil end, GetContainerItemQuestInfo = function() end,
        UseContainerItem = function() casts = casts + 1 end }
    ns.BagIDs = function() return { 0 } end
    _G.IsPlayerSpell = function(id) return id == 13262 end
    _G.GetItemInfo = function(id)
        if id == 5 then return "Green Boots", nil, 2, 12, 15, nil, nil, nil, "INVTYPE_FEET", "i5", 30, 4, 2, 1 end
        if id == 8 then return "Rat Tail", nil, 0, 1, 0, nil, nil, nil, "", "i8", 12, 15, 0, 0 end
    end
    ns.Market.Price = function(id) return ({ [10940] = 100, [10938] = 1000 })[id] end
    D.SetDisenchanter("Torpor-Realm")
    local b = B.DisenchantBucket()
    eq(#b, 2, "both stacks of the green; the rat tail is not in it"); eq(b[1].slot, 1); eq(b[2].locked, true)
    eq(TL.reg["disenchant.prepare_next"].kind, "prepare")
    local r = TL.Call("disenchant.prepare_next", {}); assert(r.ok, tostring(r.err))
    eq(casts, 0, "the call alone does nothing"); eq(D.picked, nil)
    eq(TL.Click(1), true); eq(casts, 0, "preparing never uses an item"); eq(D.picked.slot, 1, "the first unlocked stack is shown")
    D.SetDisenchanter("Cy-Realm") -- someone else is the disenchanter: this character mails, nothing to prepare
    B.Dirty("ctx"); eq(#B.DisenchantBucket(), 0)
    eq(TL.Call("disenchant.prepare_next", {}).ok, false)
end

-- review round 1
function T.test_f393_r1_a_bought_back_item_is_never_routed()
    local B = load(); chainDB()
    B.LearnBuyback(50)
    local function judge(label)
        local f = de({ deSkillPoint = true, deBought = true, deMe = true })
        local s = B.Categorize(f); assert(s ~= "disenchant" and s ~= "mail", label .. ": " .. tostring(s))
        f = de({ deMe = false, deTo = "Cy-Realm", mailable = true })
        s = B.Categorize(f); assert(s ~= "mail", label .. " mail: " .. tostring(s))
        f = { id = 50, kind = "hide", soulboundUnusable = true, vendorTotal = 800, deValue = 500, deKnows = true }
        s = B.Categorize(f); assert(s ~= "sell" and s ~= "disenchant", label .. " soulbound: " .. tostring(s))
    end
    judge("default")
    B.RuleOff("learned", true); judge("learned off")
    B.RuleOff("learned", false); B.RuleMove("learned", 99); judge("learned moved last")
    for _, k in ipairs({ "disenchanter", "deskill", "soulbound" }) do B.RuleReset(); B.RuleMove(k, -99); judge("first " .. k) end
    B.SetLearn(false); B.RuleReset()
    eq(B.Categorize(de()), "disenchant", "learning switched off: nothing is applied from what was learned")
end
function T.test_f393_r1_mail_needs_a_known_unbound_slot()
    local B, ns = load(); chainDB()
    eq(B.Categorize(de({ deMe = false, deTo = "Cy-Realm" })), "auction", "unknown slot (bank, alt): never mailed")
    eq(B.Categorize(de({ deMe = false, deTo = "Cy-Realm", mailable = true })), "mail")
    -- the facts: bags merge the slots of one id, a bound copy wins; BoP and quest-bind items are never mailable
    _G.TorporSimCharDB = {}
    _G.GetItemInfo = function(id) return "Green Boots", nil, 2, 12, 15, nil, nil, nil, "INVTYPE_FEET", "i5", 30, 4, 2, id == 5 and 2 or 1 end
    local ctx = B.Context()
    eq(B.Facts(5, ctx, { slot = true }).mailable, true, "an unbound BoE slot")
    eq(B.Facts(5, ctx, { slot = true, bound = true }).mailable, nil)
    eq(B.Facts(5, ctx, { slot = true, anyBound = true }).mailable, nil, "one bound copy among several: bound wins")
    eq(B.Facts(5, ctx).mailable, nil, "no slot")
    eq(B.Facts(6, ctx, { slot = true }).mailable, nil, "BoP (bind 1)")
    eq(B.Facts(5, ctx, { slot = true, quest = true }).mailable, nil)
    -- ReadBags: two stacks of one id, one bound
    _G.C_Container = { GetContainerNumSlots = function() return 2 end, GetContainerNumFreeSlots = function() return 0, 0 end,
        GetContainerItemInfo = function(b, sl) return { itemID = 5, stackCount = 1, isBound = sl == 1 } end, GetContainerItemQuestInfo = function() end }
    ns.BagIDs = function() return { 0 } end
    local _, extra = B.ReadBags()
    eq(extra[5].anyBound, true); eq(extra[5].bound, nil, "not all bound"); eq(extra[5].slot, true)
end
function T.test_f393_r1_soulbound_only_for_green_and_blue()
    Mock.reset()
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Level", "Disenchant", "Butler")
    local B = ns.Butler
    _G.TorporSimCharDB = {}
    ns.ItemData = { "5;feet;12;plate;WARRIOR;sta=1;x" }
    _G.GetItemInfo = function(id) return "Boots", nil, id == 5 and 2 or 4, 12, 15, nil, nil, nil, "INVTYPE_FEET", "i5", 30, 4, 2, 1 end
    local ctx = B.Context(); ctx.de = { set = true, knows = true, skillOn = true }
    eq(B.Facts(5, ctx, { bound = true }).soulboundUnusable, true, "green")
    ns.ItemData = { "6;feet;12;plate;WARRIOR;sta=1;x" }
    eq(B.Facts(6, ctx, { bound = true }).soulboundUnusable, nil, "an epic: not until the item table is verified in game")
end

return T
