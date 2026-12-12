-- Ledger: money attribution per context, own-character mail left out, day rollups, mailbox visits and the best haul, the popup's
-- count-up (exact end, the sound once after it), FIFO provenance (looted, bought, crafted), profit by method, bought, by item.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, H = 86400, 3600
local NOW = os.time({ year = 2026, month = 12, day = 9, hour = 15 })

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = { chars = { ["Alt-Realm"] = {} } }
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Mailbox")
    return ns, ns.Ledger
end

function T.test_money_attribution_per_context()
    local _, G = setup()
    local A = G.Attribute
    assert(A(500, { merchant = true }, NOW) == "vendor" and A(-500, { merchant = true }, NOW) == "vendorbuy")
    assert(A(-900, { merchant = true, repair = NOW - 1 }, NOW) == "repair" and A(-900, { merchant = true, repair = NOW - 60 }, NOW) == "vendorbuy")
    assert(A(300, { quest = NOW }, NOW) == "quest" and A(12, { loot = NOW - 1 }, NOW) == "loot" and A(12, { loot = NOW - 30 }, NOW) == "otherIn")
    assert(A(100, { trade = true }, NOW) == "trade" and A(-80, { taxi = true }, NOW) == "flight" and A(-1000, { trainer = true }, NOW) == "training")
    assert(A(-60, { ah = true, post = NOW }, NOW) == "deposit" and A(-5000, { ah = true }, NOW) == "ahbuy")
    assert(A(-30, { mailbox = true }, NOW) == "postage" and A(-30, {}, NOW) == "otherOut" and A(0, {}, NOW) == nil)
    -- mail money: matched by amount, auction sale vs other
    local ctx = { mailbox = true, mailQ = { { money = 700, kind = "mail" }, { money = 1900, kind = "auction", sale = { name = "Linen" } } } }
    local cat, m = A(1900, ctx, NOW)
    assert(cat == "auction" and m.sale.name == "Linen" and #ctx.mailQ == 1)
    assert(A(700, ctx, NOW) == "mail")
end

function T.test_own_character_mail_is_not_income_or_spending()
    local _, G = setup()
    assert(G.IsOwn("Alt") and G.IsOwn("Alt-Realm") and not G.IsOwn("Bob"))
    local ctx = { mailbox = true, mailQ = { { money = 5000, kind = "own" } } }
    assert(G.Attribute(5000, ctx, NOW) == "own")
    assert(G.Attribute(-5030, { mailbox = true, sendOwn = NOW }, NOW) == "own")
    G.Record("own", 5000, NOW)
    assert(#G.DB().ev == 0, "nothing recorded")
    -- through the client: a mail from Alt, taken in the mailbox
    _G.GetInboxHeaderInfo = function() return nil, nil, "Alt", "gold", 5000 end
    _G.GetInboxInvoiceInfo = function() return nil end
    local money = 10000
    _G.GetMoney = function() return money end
    G.OnEvent("PLAYER_ENTERING_WORLD"); G.OnEvent("MAIL_SHOW")
    G.MailTake(1); money = 15000; G.OnMoney(NOW)
    local t = G.Totals(0, NOW, nil)
    assert(t.inSum == 0 and t.outSum == 0, "own gold moves nothing")
end

function T.test_day_rollups_and_raw_window()
    local _, G = setup()
    G.Record("vendor", 100, NOW - 20 * DAY, "Me-Realm")
    G.Record("vendor", 50, NOW - DAY, "Me-Realm")
    G.Record("repair", 30, NOW - DAY + 60, "Me-Realm")
    G.Record("loot", 7, NOW, "Alt-Realm")
    local l = G.DB()
    assert(#l.ev == 3, "raw events: the last 14 days")
    assert(l.days["Me-Realm"][G.Day(NOW - 20 * DAY)].vendor == 100, "days kept forever")
    local all = G.Totals(0, NOW)
    assert(all.inSum == 157 and all.outSum == 30 and all.net == 127 and all["in"].vendor == 150)
    local me = G.Totals(G.Bounds("7d", NOW), NOW, "Me-Realm")
    assert(me.inSum == 50 and me.outSum == 30 and #me.days == 1 and me.perDay[G.Day(NOW - DAY)].repair == 30)
    local today = G.Totals(G.Bounds("today", NOW), NOW)
    assert(today.inSum == 7)
    local s = G.Totals(NOW - 2 * DAY, NOW, nil, true)
    assert(s.inSum == 57, "session: raw events")
    G.Balance(1000, NOW - 2 * DAY, "Me-Realm"); G.Balance(400, NOW, "Me-Realm"); G.Balance(50, NOW - DAY, "Alt-Realm")
    local line = G.GoldLine(NOW - 2 * DAY, NOW)
    assert(#line == 3 and line[1].v == 1000 and line[2].v == 1050 and line[3].v == 450, line[3] and line[3].v)
end

function T.test_visits_and_best_haul()
    local _, G = setup()
    G.VisitStart(NOW - DAY, "Me-Realm")
    G.VisitMoney("auction", 23563, { name = "Sword", q = 1 }); G.VisitMoney("auction", 500, { name = "Linen", q = 20 }); G.VisitMoney("mail", 100)
    G.visit.read = 3
    local v1 = G.VisitEnd()
    assert(v1.total == 24163 and v1.src.auction == 24063 and #v1.sales == 2 and G.Best(v1).name == "Sword")
    G.VisitStart(NOW, "Me-Realm"); G.VisitMoney("auction", 900, { name = "Linen", q = 30 }); G.VisitEnd()
    G.VisitStart(NOW); assert(G.VisitEnd() == nil, "an empty visit is not kept")
    local rows, f = G.Visits(0, NOW)
    assert(#rows == 2 and rows[1].t == NOW and rows[2].isBest and not rows[1].isBest and f.total == 25063 and f.best == v1)
end

function T.test_count_up_exact_end_and_one_sound()
    local _, G = setup()
    assert(G.CountUp(44671, 0) == 0 and G.CountUp(44671, 1.5) == 44671 and G.CountUp(44671, 9) == 44671)
    local mid = G.CountUp(44671, 0.75)
    assert(mid > 44671 / 2 and mid < 44671, "ease-out: past half at half time")
    local played = 0
    _G.PlaySound = function(id) assert(id == 120); played = played + 1 end
    local c = G.Counter(44671, 1.5, G.Ding)
    local last
    for _ = 1, 10 do last = c.Tick(0.1); assert(played == 0, "no sound while counting") end
    for _ = 1, 10 do last = c.Tick(0.1) end
    assert(last == 44671 and played == 1, "exact total, one ding")
    G.DB().opt.sound = false
    local c2 = G.Counter(5, 1, G.Ding); c2.Tick(2)
    assert(played == 1, "sound off")
end

function T.test_fifo_provenance_and_profit_by_method()
    local ns, G = setup()
    G.LootLine("You receive loot: |cffffffff|Hitem:2589::::|h[Linen Cloth]|h|rx5.") -- 5 looted
    G.Bought({ id = 2589, name = "Linen Cloth", q = 10, paid = 300, at = NOW - H })    -- 10 bought at 30 each
    G.craftCost = function(id) assert(id == 2589); return 12, "Tailoring" end
    G.LootLine("You create: |cffffffff|Hitem:2589::::|h[Linen Cloth]|h|rx4.")       -- 4 crafted at 12
    local a = G.Take(2589, 5)
    assert(a.m == "farmed" and a.cost == 0)
    local b = G.Take(2589, 12) -- 10 bought + 2 crafted
    assert(b.m == "flipped" and b.cost == 300 + 24)
    local c = G.Take(2589, 3) -- 2 crafted + 1 unknown
    assert(c.m == "crafted" and c.prof == "Tailoring" and c.cost == nil, "a unit with no lot: cost unknown")
    -- sales through PriceHistory pick their method; vendor sales are Vendored
    G.AddLot(7, "loot", 2, 0); G.AddLot(8, "crafted", 1, 400, "Leatherworking")
    local P = ns.PriceHistory
    P.Outcome({ k = "sold", id = 7, q = 2, u = 100, at = NOW - 60, money = 190 })
    P.Outcome({ k = "sold", id = 8, q = 1, u = 1000, at = NOW - 50, money = 950 })
    P.Outcome({ k = "sold", id = 9, q = 1, u = 50, at = NOW - 40 })
    G.VendorSale(10, 3, 75, NOW - 30)
    local groups, tot = G.ByMethod(G.Sales(0, NOW))
    assert(groups[1].label == "Leatherworking" and groups[1].profit == 550, groups[1].label)
    local by = {}
    for _, g in ipairs(groups) do by[g.key] = g end
    assert(by.farmed.profit == 190 and by.vendored["in"] == 75 and by.other["in"] == 48)
    assert(tot.noCost == 2 and tot.n == 4 and tot["in"] == 190 + 950 + 48 + 75 and tot.profit == tot["in"] - 400)
    local im = G.ItemByMethod(8, 0, NOW)
    assert(im.crafted.n == 1 and im.crafted["in"] == 950)
end

function T.test_bought_and_by_item()
    local _, G = setup()
    G.Bought({ id = 1, name = "Copper Ore", q = 20, paid = 2000, at = NOW - 3 * DAY, c = "Me-Realm" })
    G.Bought({ id = 1, name = "Copper Ore", q = 10, paid = 900, at = NOW - DAY, c = "Me-Realm" })
    G.Bought({ id = 2, name = "Tin Ore", q = 5, paid = 1000, at = NOW - DAY, c = "Alt-Realm" })
    local rows, s = G.BoughtRows(0, NOW)
    assert(#rows == 3 and s.spent == 3900 and s.items == 35 and s.buys == 3 and s.most.name == "Copper Ore" and s.most.q == 30)
    assert(rows[1].t == NOW - DAY and rows[3].each == 100)
    assert(#G.BoughtRows(0, NOW, "Alt-Realm") == 1 and #G.BoughtRows(0, NOW, nil, "tin") == 1)
    local items = G.ByItem({ { id = 1, q = 2, net = 100, t = 5 }, { id = 2, q = 1, net = 500, t = 6 }, { id = 1, q = 3, net = 450, t = 9 } })
    assert(items[1].id == 1 and items[1]["in"] == 550 and items[1].sold == 5 and items[1].sales == 2 and items[1].each == 110 and items[1].last == 9 and items[1].rank == 1)
    assert(items[2].rank == 2 and items[2].id == 2)
end

function T.test_everything_panel()
    local ns, G = setup()
    local P = ns.PriceHistory
    P.Outcome({ k = "sold", id = 1, q = 2, u = 100, at = NOW - 60, money = 190 })
    P.Outcome({ k = "sold", id = 2, q = 1, u = 1000, at = NOW - 50 })
    P.Outcome({ k = "expired", id = 3, at = NOW - 40 })
    local e = G.Everything(0, NOW)
    assert(e.sold == 3 and e.expired == 1 and e.takenIn == 190 + 950 and e.cut == 10 + 50 and e.items == 2 and math.abs(e.pct - 2 / 3) < 1e-9)
end

-- F364: a fake inbox: letters {sender, subject, money, cod, items = {{id, q}}, canReply, returned, inv}
local function inbox(letters)
    _G.ATTACHMENTS_MAX_RECEIVE = 16
    _G.GetInboxNumItems = function() return #letters, #letters + 15 end
    _G.GetInboxHeaderInfo = function(i)
        local m = letters[i]
        if not m then return nil end
        return nil, nil, m.sender, m.subject, m.money or 0, m.cod or 0, 3, #(m.items or {}), false, m.returned or false, false, m.canReply ~= false, false
    end
    _G.GetInboxInvoiceInfo = function(i) return letters[i] and letters[i].inv end
    _G.GetInboxItem = function(i, s) local a = letters[i] and (letters[i].items or {})[s]; if a then return "x", a[1], "tex", a[2], 1, true end end
end

function T.test_mail_kinds_in_spec_order()
    local _, G = setup()
    inbox({ { sender = "Bob", cod = 50, items = { { 1, 1 } } }, { sender = "Auction House", subject = "Auction successful: Linen", inv = "seller", money = 900 },
        { sender = "Auction House", subject = "Outbid on Linen", money = 300, canReply = false }, { sender = "Postmaster", subject = "Hi", canReply = false, money = 5 },
        { sender = "Bob", returned = true, items = { { 1, 1 } } }, { sender = "Alt", money = 7 }, { sender = "Bob", money = 7 }, { sender = "Bob", items = { { 1, 1 } } },
        { sender = "Bob", subject = "hi" } })
    local want = { "cod", "ah_sold", "ah_outbid", "system", "returned", "own", "player_gold", "player_items", "player_letter" }
    for i, k in ipairs(want) do assert(G.Kind(i) == k, i .. ": " .. tostring(G.Kind(i))) end
    assert(G.Kind(99) == nil)
end

function T.test_ledger_items_confirmed_on_success_only()
    local _, G = setup()
    inbox({ { sender = "Bob", items = { { 2589, 5 }, { 2592, 2 } } }, { sender = "Auction House", subject = "Auction expired: Ore", canReply = false, items = { { 2770, 20 }, { 2771, 4 } } } })
    G.OnEvent("MAIL_SHOW")
    G.ItemTake(1, 1); G.OnEvent("MAIL_SUCCESS", 2589)
    G.ItemTake(1, 2); G.OnEvent("MAIL_FAILED", 2592)
    local v = G.visit
    assert(v.items[2589] == 5 and v.items[2592] == nil, "the failed take is dropped")
    -- AutoLootMailItem notes every attachment; each success confirms its own item, a failure drops only that one
    G.LetterTake(2); G.OnEvent("MAIL_SUCCESS", 2770); G.OnEvent("MAIL_FAILED", 2771)
    assert(v.items[2770] == 20 and v.items[2771] == nil and #G.takes == 0)
    -- a success without an item id confirms the whole letter
    G.LetterTake(2); G.OnEvent("MAIL_SUCCESS")
    assert(v.items[2770] == 40 and v.items[2771] == 4)
    assert(v.byKind.player_items.q == 5 and v.byKind.ah_expired.q == 44, "items by kind")
    local kept = G.VisitEnd()
    assert(kept == v and kept.total == 0, "a visit with only items is kept")
end

-- a take the client never answers (a double click, a failure eaten by a pending send) must not block the later ones
function T.test_ledger_item_success_finds_its_take_past_a_stale_one()
    local _, G = setup()
    inbox({ { sender = "Bob", items = { { 2589, 5 } } }, { sender = "Bob", items = { { 2592, 2 } } } })
    G.OnEvent("MAIL_SHOW")
    G.ItemTake(1, 1); G.ItemTake(1, 1); G.OnEvent("MAIL_SUCCESS", 2589)
    G.ItemTake(2, 1); G.OnEvent("MAIL_SUCCESS", 2592)
    assert(G.visit.items[2589] == 5 and G.visit.items[2592] == 2, "later take counted: " .. tostring(G.visit.items[2592]))
end

function T.test_visit_by_kind_totals()
    local _, G = setup()
    inbox({ { sender = "Auction House", subject = "Auction successful: Linen", inv = "seller", money = 900 }, { sender = "Auction House", subject = "Outbid on Ore", money = 300, canReply = false },
        { sender = "Alt", money = 5000 }, { sender = "Bob", money = 70 } })
    local money = 1000
    _G.GetMoney = function() return money end
    G.OnEvent("PLAYER_ENTERING_WORLD"); G.OnEvent("MAIL_SHOW")
    for i, m in ipairs({ 900, 300, 5000, 70 }) do G.MailTake(i); money = money + m; G.OnMoney(NOW) end
    local v = G.visit
    assert(v.byKind.ah_sold.c == 900 and v.byKind.ah_outbid.c == 300 and v.byKind.own.c == 5000 and v.byKind.player_gold.c == 70 and v.byKind.ah_sold.n == 1)
    assert(v.total == 1270, "gold from your own characters is not income: " .. v.total)
    local g = G.GoldByKind(v)
    assert(g[1].key == "own" and g[1].c == 5000 and g[2].key == "auction" and g[3].key == "refund" and g[4].key == "player" and #g == 4, g[1].key)
end

-- F403: the site's mail companion. COD payments are their own kind; the summary per visit is gold by kind (AH sold, COD, player)
-- and letters left, plus letters expiring within 3 days per character: counts only, never a sender, subject or item
function T.test_f403_cod_kind_and_mail_summary_counts_only()
    setup()
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Mailbox", "Chars")
    local G = ns.Ledger
    _G.TorporSimDB.chars["Alt-Realm"] = { name = "Alt", mailIn = { { from = "Bob", expiresAt = NOW + DAY, items = 1, money = 0 },
        { from = "Bob", expiresAt = NOW + 10 * DAY, items = 0, money = 5 }, { from = "Bob", expiresAt = NOW + DAY, items = 0, money = 0 } } }
    inbox({ { sender = "Auction House", subject = "Auction successful: Linen", inv = "seller", money = 900 }, { sender = "Bob", subject = "COD Payment: Linen", money = 500 },
        { sender = "Bob", subject = "hi", money = 70 }, { sender = "Alt", money = 5000 } })
    local money = 1000
    _G.GetMoney = function() return money end
    G.OnEvent("PLAYER_ENTERING_WORLD"); G.OnEvent("MAIL_SHOW")
    for i, m in ipairs({ 900, 500, 70, 5000 }) do G.MailTake(i); money = money + m; G.OnMoney(NOW) end
    assert(G.visit.byKind.cod_paid and G.visit.byKind.cod_paid.c == 500, "COD payment kind")
    G.OnEvent("MAIL_INBOX_UPDATE"); G.VisitEnd()
    G.DB().visits[#G.DB().visits + 1] = { t = NOW - DAY, c = "Alt-Realm", total = 4321, src = { auction = 4000, mail = 321 } } -- before F364: no byKind
    local cod = false
    for _, g in ipairs(G.GoldByKind(G.DB().visits[1])) do if g.key == "cod" then cod = g.c == 500 end end
    assert(cod, "the popup lists COD payments")
    local s = G.MailSummary(NOW - 30 * DAY, NOW + 1, nil, NOW)
    assert(s.visits == 2 and s.total == 1470 + 4321, "visits, total: " .. tostring(s.total))
    local a, b = s.list[1], s.list[2]
    assert(a.ah == 900 and a.cod == 500 and a.player == 70 and a.left == 19 and a.t == NOW and a.c == G.Me():match("^[^-]+"), "newest visit by kind")
    assert(b.ah == 4000 and b.cod == 0 and b.player == 321 and b.c == "Alt", "an old visit from its categories")
    assert(#s.expiring == 1 and s.expiring[1].name == "Alt" and s.expiring[1].n == 1, "expiring within 3 days, letters with something only")
    local js = ns.Json.encode(s)
    assert(not js:find("Bob") and not js:find("Linen") and not js:find("COD Payment") and not js:find("hi\"", 1, true), "counts only: " .. js)
    -- one character
    s = G.MailSummary(NOW - 30 * DAY, NOW + 1, "Alt-Realm", NOW)
    assert(s.visits == 1 and #s.list == 1 and #s.expiring == 1, "scoped")
end

function T.test_f403_john_tool_mail_this_character_only()
    setup()
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Chars", "Tools")
    local G, TL = ns.Ledger, ns.Tools
    G.RegisterTools()
    _G.TorporSimDB.chars["Alt-Realm"] = { name = "Alt", mailIn = { { expiresAt = NOW + DAY, items = 1 } } }
    G.DB().visits = { { t = NOW - 60, c = G.Me(), total = 900, src = { auction = 900 }, left = 2 }, { t = NOW - 30, c = "Alt-Realm", total = 4444, src = { auction = 4444 } } }
    local r = TL.Call("ledger.mailbox", { range = "7d" })
    assert(r.ok and r.r.visits == 1 and r.r.ah == 900 and r.r.cod == 0 and r.r.player == 0 and r.r.left == 2 and r.r.expiring == 0, tostring(r.err))
end

-- review r1: the sums cover every visit in the range (not only the 20 listed); expiring finds this character under its
-- TorporSimDB.chars key ("First Surname-Realm", ns.CharKey), which is not G.Me()'s "First-Realm"
function T.test_f403_john_tool_sums_all_visits_and_finds_own_expiring()
    setup()
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Chars", "Tools")
    local G, TL = ns.Ledger, ns.Tools
    ns.CharKey = function() return "Torpor Surname-Realm" end
    G.RegisterTools()
    _G.TorporSimDB.chars["Torpor Surname-Realm"] = { name = "Torpor", mailIn = { { expiresAt = NOW + DAY, items = 1 } } }
    G.DB().visits = {}
    for i = 1, 25 do G.DB().visits[i] = { t = NOW - 60 * i, c = G.Me(), total = 100, src = { auction = 100 } } end
    local r = TL.Call("ledger.mailbox", { range = "7d" })
    assert(r.ok and r.r.visits == 25 and r.r.ah == 2500, "all visits summed: " .. tostring(r.r and r.r.ah))
    assert(r.r.expiring == 1, "own expiring letters: " .. tostring(r.r.expiring))
end

function T.test_visit_sent_returned_and_letters_left()
    local _, G = setup()
    inbox({ { sender = "Bob", items = { { 1, 1 } } } })
    _G.ATTACHMENTS_MAX_SEND = 12
    local price, money = 230, 200
    _G.GetSendMailPrice = function() return price end
    _G.GetSendMailMoney = function() return money end
    _G.GetSendMailItem = function(s) if s <= 2 then return "x", 1, "tex", 1 end end
    G.OnEvent("MAIL_SHOW")
    G.SendNote("Bob"); G.OnEvent("MAIL_SEND_SUCCESS")
    G.SendNote("Alt"); G.OnEvent("MAIL_SEND_SUCCESS")
    price, money = 60, 0
    G.SendNote("Bob"); G.OnEvent("MAIL_FAILED")
    local s = G.visit.sent
    assert(s.n == 2 and s.postage == 60 and s.money == 200 and s.alts == 200 and s.items == 4, "the failed send is dropped")
    G.Returned(1)
    G.OnEvent("MAIL_INBOX_UPDATE")
    assert(G.visit.returned == 1 and G.visit.left == 16 and G.visit.capLeft == 15)
    local v = G.VisitEnd()
    assert(v and v.left == 16, "a visit that only sent mail is kept")
end

function T.test_ledger_john_tools()
    setup()
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Tools")
    local G, TL = ns.Ledger, ns.Tools
    assert(G.RegisterTools() == true and G.RegisterTools() == false, "registers once")
    G.Record("vendor", 500, NOW - 60, G.Me()); G.Record("repair", 90, NOW - 30, G.Me())
    G.VisitStart(NOW - 120, G.Me()); G.VisitMoney("auction", 900, { name = "Linen", q = 2 }); G.visit.items[2589] = 5; G.visit.left = 3; G.VisitEnd()
    local r = TL.Call("ledger.totals", { range = "today" })
    assert(r.ok and r.r["in"] == 500 and r.r.out == 90 and r.r.net == 410, r.err)
    r = TL.Call("ledger.visits", { n = 1 })
    assert(r.ok and #r.r == 1 and r.r[1].gold == 900 and r.r[1].items == 5 and r.r[1].left == 3 and r.r[1].min == 2, r.err)
    assert(not TL.Call("ledger.totals", { range = "forever" }).ok)
    local res = TL.RunAll({ { name = "ledger.visits", args = { n = 3 } } })
    assert(res[1].r ~= "too big", "fits the strip")
end

-- wave-4 review: John's results reach the server; alt gold and alt mail never may (alts-datastore rule 2), so the ledger tools
-- answer for the logged-in character only
function T.test_ledger_john_tools_logged_in_character_only()
    setup()
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Tools")
    local G, TL = ns.Ledger, ns.Tools
    G.RegisterTools()
    local me = G.Me()
    G.Record("vendor", 500, NOW - 60, me); G.Record("vendor", 7000, NOW - 50, "Alt-Realm")
    G.VisitStart(NOW - 300, "Alt-Realm"); G.VisitMoney("auction", 4444, { name = "Linen", q = 2 }); G.VisitEnd()
    G.VisitStart(NOW - 120, me); G.VisitMoney("auction", 900, { name = "Linen", q = 2 }); G.VisitEnd()
    local r = TL.Call("ledger.totals", { range = "today" })
    assert(r.ok and r.r["in"] == 500, "no alt gold: " .. tostring(r.ok and r.r["in"] or r.err))
    r = TL.Call("ledger.visits", { n = 3 })
    assert(r.ok and #r.r == 1 and r.r[1].gold == 900, "no alt mailbox visit: " .. tostring(r.ok and #r.r or r.err))
end

-- F057: gold/hour (mailbox money left out), burn, AH fees (cut + deposits, expired/cancelled lost), goal countdown
function T.test_pace_burn_fees_and_goal_eta()
    local ns, G = setup()
    local me = G.Me()
    G.Record("loot", 3000, NOW - 1700, me); G.Record("vendor", 1000, NOW - 1000, me)
    G.Record("auction", 9000, NOW - 600, me) -- a mailbox visit: not this hour's earning
    G.Record("repair", 500, NOW - 500, me); G.Record("deposit", 120, NOW - 400, me)
    G.Record("loot", 99999, NOW - 100, "Alt-Realm") -- another character
    local P = ns.PriceHistory
    P.Outcome({ k = "sold", id = 1, q = 2, u = 1000, at = NOW - 300, money = 1900 })
    P.Outcome({ k = "expired", id = 3, at = NOW - 200 }); P.Outcome({ k = "cancelled", id = 4, at = NOW - 100 })
    local p = G.Pace(NOW - 1800, NOW, me, true)
    assert(p.mailIn == 9000 and p.net == 13000 - 620, tostring(p.net))
    assert(p.perHour == (4000 - 620) * 2 and p.burnHour == 620 * 2, tostring(p.perHour))
    assert(p.gross == 2000 and p.cut == 100 and p.deposits == 120 and p.fees == 220 and p.lost == 2, tostring(p.fees))
    assert(math.abs(p.feePct - 0.11) < 1e-9)
    -- day ranges: per day, not per hour; a range with no data yet counts from the first recorded day
    local d = G.Pace(NOW - 6 * DAY, NOW, me, false)
    assert(d.perHour == nil and d.days == 1 and d.perDay == 13000 - 620 and d.burnDay == 620, tostring(d.days))
    -- under 5 minutes: no gold/hour yet
    assert(G.Pace(NOW - 120, NOW, me, true).perHour == nil)
    -- the countdown: gold/hour first, else per day; nothing when not earning
    assert(G.GoalEta(0, p) == 0 and G.GoalEta(6760, p) == 3600)
    assert(G.GoalEta(12380, { perDay = 12380 }) == DAY and G.GoalEta(5, { perHour = -1 }) == nil)
end

function T.test_pace_john_tool_this_character()
    setup()
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Tools")
    local G, TL = ns.Ledger, ns.Tools
    G.RegisterTools()
    G.session = NOW - 3600
    G.Record("loot", 2000, NOW - 60, G.Me()); G.Record("loot", 7000, NOW - 50, "Alt-Realm")
    local r = TL.Call("ledger.pace", { range = "session" })
    assert(r.ok and r.r.perHour == 2000 and r.r.net == 2000 and r.r.fees == 0, r.err or tostring(r.r.perHour))
    r = TL.Call("ledger.pace", { range = "7d" })
    assert(r.ok and r.r.perDay == 2000 and r.r.perHour == nil, r.err)
end

-- F057 review: per day counts from the ledger's first recorded day (a break with no money events still counts), and a short
-- session has no per-day pace (its net is not a day's)
function T.test_pace_per_day_counts_quiet_days_and_short_session_has_no_day_pace()
    local _, G = setup()
    local me = G.Me()
    G.Balance(5000, NOW - 20 * DAY, me) -- logged in 20 days ago, no money moved since until today
    G.Record("loot", 3000, NOW - 60, me)
    local d = G.Pace(G.Bounds("30d", NOW), NOW, me, false)
    assert(d.days == 21 and d.perDay == math.floor(3000 / 21 + 0.5), tostring(d.days))
    local s = G.Pace(NOW - 120, NOW, me, true)
    assert(s.perHour == nil and s.perDay == nil and G.GoalEta(1000, s) == nil, tostring(s.perDay))
end

-- F169: paid-run customer ledger. Customer names stay on this machine; John gets counts and totals only
function T.test_paid_run_ledger_private_totals()
    Mock.reset()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = { chars = { ["Alt-Realm"] = {} } }
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Tools")
    local G = ns.Ledger
    local me = G.Me()
    G.RunPaid("Bob Marsh", 500000, "SM", NOW - 3600)
    G.RunPaid("Bob Marsh", 300000, "RFK", NOW - 1800)
    G.RunPaid("Cy Rook", 200000, nil, NOW - 60)
    G.RunPaid("Cy Rook", 0, nil, NOW)           -- nothing paid: not a run
    G.RunPaid("Alt", 900000, nil, NOW)          -- my own character: not a customer
    local t = G.RunTotals(0, NOW + 1, me)
    assert(t.n == 3 and t.sum == 1000000 and t.customers == 2 and t.repeats == 1, "n=" .. tostring(t.n) .. " sum=" .. tostring(t.sum))
    assert(G.RunTotals(NOW - 100, NOW, me).n == 1, "range")
    assert(G.RunTotals(0, NOW + 1, "Other-Realm").n == 0, "other character")
    for i = 1, G.RUNS_MAX + 20 do G.RunPaid("X" .. i, 1, nil, NOW) end
    assert(#G.DB().runs <= G.RUNS_MAX, "bounded")
    G.DB().runs = {}
    _G.C_Timer = { After = function() end }
    _G.UnitFullName = function(u) if u == "player" then return "Torpor", "Realm" end end -- NPC (the trade partner): the name alone, via UnitName
    _G.IsInInstance = function() return true, "party" end
    local un = _G.UnitName
    _G.UnitName = function(u) if u == "NPC" then return "Dee Vale" end return un and un(u) or "Torpor" end
    local money, tin = 100, 0
    _G.GetMoney = function() return money end
    _G.GetTargetTradeMoney = function() return tin end
    G.OnEvent("PLAYER_ENTERING_WORLD"); G.OnEvent("TRADE_SHOW"); tin = 250000
    G.OnEvent("TRADE_ACCEPT_UPDATE", 1, 1); G.OnEvent("TRADE_CLOSED")
    money = 100 + 250000; G.OnMoney(NOW)
    assert(G.RunTotals(0, NOW + 1, me).sum == 250000, "trade in a dungeon is a paid run")
    -- John: totals only, no name anywhere
    local r = ns.Tools.Call("ledger.runs", { range = "all" })
    assert(r.ok, tostring(r.err))
    assert(r.r.n == 1 and r.r.sum == 250000 and r.r.customers == 1, ns.Json.encode(r.r))
    local blob = ns.Json.encode(r.r)
    assert(not blob:find("Dee") and not blob:find("Vale"), "no names")
end

-- F169 review r1: a run is only a trade that was accepted in a dungeon ("party"), for the exact gold the partner put in
local function runSetup(kind)
    Mock.reset()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = { chars = { ["Alt-Realm"] = {} } }
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Tools")
    local G = ns.Ledger
    _G.IsInInstance = function() return kind ~= "none", kind end
    _G.UnitFullName = function(u) if u == "player" then return "Torpor", "Realm" end end -- NPC (the trade partner): the name alone, via UnitName
    _G.C_Timer = { After = function() end } -- the 1 s trade-context hold never fires inside the test
    _G.UnitName = function(u) if u == "NPC" then return "Dee Vale" end return "Torpor" end
    local st = { money = 100, tin = 0 }
    _G.GetMoney = function() return st.money end
    _G.GetTargetTradeMoney = function() return st.tin end
    G.OnEvent("PLAYER_ENTERING_WORLD")
    return ns, G, st
end
local function trade(G, st, gold)
    G.OnEvent("TRADE_SHOW"); st.tin = gold
    G.OnEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    G.OnEvent("TRADE_CLOSED")
    st.money = st.money + gold; G.OnMoney(NOW)
end
function T.test_paid_run_only_for_the_accepted_trade()
    local ns, G, st = runSetup("party")
    trade(G, st, 250000)
    local me = G.Me()
    assert(G.RunTotals(0, NOW + 1, me).sum == 250000, "the accepted trade counts")
    assert(G.DB().runs[1].who == "Dee Vale", "stored name")
    -- loot gold right after the trade is not a run
    st.money = st.money + 777; G.OnMoney(NOW)
    assert(G.RunTotals(0, NOW + 1, me).n == 1, "stale partner: loot after a trade")
    -- a trade with another amount than the partner put in, or not accepted by both, is no run
    G.OnEvent("TRADE_SHOW"); st.tin = 500; G.OnEvent("TRADE_ACCEPT_UPDATE", 1, 0); G.OnEvent("TRADE_CLOSED")
    st.money = st.money + 500; G.OnMoney(NOW)
    assert(G.RunTotals(0, NOW + 1, me).n == 1, "cancelled trade")
end
function T.test_paid_run_not_in_raid_or_outside()
    for _, kind in ipairs({ "raid", "pvp", "none" }) do
        local _, G, st = runSetup(kind)
        trade(G, st, 250000)
        assert(G.RunTotals(0, NOW + 1, G.Me()).n == 0, kind)
    end
end
function T.test_paid_run_error_keeps_money_baseline()
    local _, G, st = runSetup("party")
    local d = G.DB(); d.runs = setmetatable({}, { __index = function() error("boom") end, __newindex = function() error("boom") end })
    G.OnEvent("TRADE_SHOW"); st.tin = 1000; G.OnEvent("TRADE_ACCEPT_UPDATE", 1, 1); G.OnEvent("TRADE_CLOSED")
    st.money = st.money + 1000; G.OnMoney(NOW)
    d.runs = {}
    st.money = st.money + 50; G.OnMoney(NOW)
    local t = G.Totals(0, NOW + 1, G.Me())
    assert(t.inSum == 1050, "baseline updated despite the error: " .. tostring(t.inSum))
end
function T.test_paid_run_keeps_realm_key_ages_out_and_clears()
    local _, G = runSetup("none")
    G.RunPaid("Bob Marsh-Realm", 10, nil, NOW)
    G.RunPaid("Alt-Realm", 10, nil, NOW) -- own, by full name
    assert(G.DB().runs[1].who == "Bob Marsh-Realm" and #G.DB().runs == 1, "Name-Realm kept")
    assert(G.RunName("Bob Marsh-Realm") == "Bob Marsh", "short for display")
    G.DB().runs[#G.DB().runs + 1] = { t = NOW - (G.KEEP_RUN_DAYS + 1) * 86400, c = G.Me(), who = "Old", a = 5 }
    G.RunPaid("Cy", 10, nil, NOW)
    assert(#G.DB().runs == 2, "old run aged out")
    G.RunClear(); assert(#G.DB().runs == 0, "cleared")
end

-- F169 review r2: partner is Name-Realm; PLAYER_MONEY may come before TRADE_CLOSED; bad rows are skipped
function T.test_paid_run_partner_has_realm_and_money_before_close()
    local ns, G, st = runSetup("party")
    _G.UnitFullName = function(u) if u == "NPC" then return "Dee", "Faraway" end return "Torpor", "Realm" end
    G.OnEvent("TRADE_SHOW"); st.tin = 90000
    G.OnEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    st.money = st.money + 90000; G.OnMoney(NOW)      -- the money lands before the window closes
    G.OnEvent("TRADE_CLOSED")
    local r = G.DB().runs
    assert(#r == 1 and r[1].who == "Dee-Faraway" and r[1].a == 90000, r[1] and r[1].who or "no run")
    -- fallback: UnitName with a realm second return
    _G.UnitFullName = function(u) if u == "player" then return "Torpor", "Realm" end end
    _G.UnitName = function(u) if u == "NPC" then return "Eve", "Otherrealm" end return "Torpor" end
    G.OnEvent("TRADE_SHOW"); st.tin = 5000; G.OnEvent("TRADE_ACCEPT_UPDATE", 1, 1); G.OnEvent("TRADE_CLOSED")
    st.money = st.money + 5000; G.OnMoney(NOW)
    assert(G.DB().runs[2].who == "Eve-Otherrealm", G.DB().runs[2] and G.DB().runs[2].who or "none")
end
function T.test_paid_run_skips_bad_rows()
    local _, G = runSetup("none")
    local d = G.DB()
    d.runs = { "junk", { t = "x", a = 5 }, { t = NOW, a = "y", who = "Q", c = G.Me() }, { t = NOW, a = 7, who = "Ok-Realm", c = G.Me() } }
    assert(G.RunTotals(0, NOW + 1, G.Me()).n == 1, "only the valid row")
    assert(G.RunPaid("Cy-Realm", 10, nil, NOW) == true)
    assert(#G.DB().runs == 2, "bad rows pruned: " .. #G.DB().runs)
end

-- F374 (spec tsm-ah-money.md M2): the AH loop's own expenses and counts
local function ahSetup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = { chars = { ["Alt-Realm"] = {} } }
    local C = {}
    _G.C_AuctionHouse = C
    _G.C_Item = { GetItemID = function(loc) return loc and loc.id end }
    _G.hooksecurefunc = function(t, name, fn) local o = t[name]; t[name] = function(...) local r = { o(...) }; fn(...); return unpack(r) end end
    C.PostItem = function() return false end
    C.PostCommodity = function() return false end
    C.CancelAuction = function() end
    C.CalculateItemDeposit = function(_, dur, q) return 40 * dur * q end
    C.CalculateCommodityDeposit = function(id, dur, q) return 10 * dur * q end
    C.GetCancelCost = function(aid) return aid == 88 and 300 or 0 end
    C.GetOwnedAuctions = function() return { { auctionID = 88, itemKey = { itemID = 2589 }, quantity = 5, status = 0 } } end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil -- the file installs nothing; the hooks go on below, once, over these fakes
    local ns = Mock.load("Json", "AH", "PriceHistory", "Ledger", "Mailbox", "Tools")
    _G.CreateFrame = cf
    ns.Ledger.Hooks()
    return ns, ns.Ledger
end

function T.test_deposit_expense_on_created()
    local _, G = ahSetup()
    local C = _G.C_AuctionHouse
    G.OnEvent("AUCTION_HOUSE_SHOW")
    C.PostItem({ id = 2589 }, 2, 1, nil, 5000) -- an item: 40 x 2 x 1
    C.PostCommodity({ id = 2770 }, 1, 20, 90) -- a commodity: 10 x 1 x 20
    assert(#G.DB().posts == 0, "nothing until the server says it is up")
    G.OnEvent("AUCTION_HOUSE_AUCTION_CREATED", 501); G.OnEvent("AUCTION_HOUSE_AUCTION_CREATED", 502)
    local p = G.DB().posts
    assert(#p == 2 and p[1].id == 2589 and p[1].q == 1 and p[1].dep == 80 and p[2].id == 2770 and p[2].q == 20 and p[2].dep == 200, tostring(#p))
    assert(p[1].c == G.Me() and p[1].t == NOW)
    -- a post the client never confirmed does not linger past the AH closing
    C.PostItem({ id = 7 }, 1, 1, nil, 1); G.OnEvent("AUCTION_HOUSE_CLOSED")
    G.OnEvent("AUCTION_HOUSE_SHOW"); G.OnEvent("AUCTION_HOUSE_AUCTION_CREATED", 503)
    assert(#G.DB().posts == 2, "no stale post")
end

function T.test_failed_post_does_not_shift_the_queue()
    local _, G = ahSetup()
    local C = _G.C_AuctionHouse
    G.OnEvent("AUCTION_HOUSE_SHOW")
    C.PostItem({ id = 7 }, 1, 1, nil, 1); G.OnEvent("AUCTION_HOUSE_POST_ERROR") -- refused: never up
    C.PostItem({ id = 2589 }, 2, 1, nil, 5000); G.OnEvent("AUCTION_HOUSE_AUCTION_CREATED", 601)
    local p = G.DB().posts
    assert(#p == 1 and p[1].id == 2589 and p[1].dep == 80, "the post that went up, not the refused one: " .. tostring(p[1] and p[1].id))
end

function T.test_csv_neutralises_formula_fields()
    local ns, G = ahSetup()
    local me = G.Me()
    G.Bought({ id = 5, name = "=HYPERLINK(1)", q = 1, paid = 10, at = NOW - 60, c = me })
    local csv = G.CSV(0, NOW, me)
    assert(csv:find(",'=HYPERLINK(1),", 1, true) and not csv:find(",=HYPERLINK", 1, true), csv)
end

function T.test_cancel_fee_recorded()
    local _, G = ahSetup()
    -- the money: the fee leaving with the AH open right after a cancel is a cancel fee, not a buy
    assert(G.Attribute(-300, { ah = true, cancel = NOW }, NOW) == "cancel" and G.Attribute(-300, { ah = true }, NOW) == "ahbuy")
    assert(G.Attribute(-60, { ah = true, cancel = NOW - 60, post = NOW }, NOW) == "deposit")
    local money = 10000
    _G.GetMoney = function() return money end
    G.OnEvent("PLAYER_ENTERING_WORLD"); G.OnEvent("AUCTION_HOUSE_SHOW")
    _G.C_AuctionHouse.CancelAuction(88)
    money = 9700; G.OnMoney(NOW)
    G.OnEvent("AUCTION_CANCELED", 88)
    local c = G.DB().cancels
    assert(#c == 1 and c[1].id == 2589 and c[1].fee == 300 and c[1].c == G.Me(), tostring(#c))
    local t = G.Totals(0, NOW, nil, true)
    assert(t.out.cancel == 300 and not t.out.ahbuy, "one expense, as a cancel fee")
    G.OnEvent("AUCTION_CANCELED", 99) -- not one we cancelled from here: nothing
    assert(#G.DB().cancels == 1)
    -- fees in the pace: cut + deposits + cancel fees
    assert(G.Pace(0, NOW, G.Me(), true).fees == 300)
end

function T.test_sell_through()
    local ns, G = ahSetup()
    local me, P = G.Me(), ns.PriceHistory
    local l = G.DB()
    for i = 1, 4 do l.posts[#l.posts + 1] = { t = NOW - 100 + i, c = me, id = 2589, q = 5, dep = 60 } end
    l.posts[#l.posts + 1] = { t = NOW - 50, c = "Alt-Realm", id = 2589, q = 5, dep = 60 }
    l.cancels[1] = { t = NOW - 20, c = me, id = 2589, fee = 300 }
    P.Outcome({ k = "sold", id = 2589, q = 5, u = 100, at = NOW - 40, money = 475, c = me })
    P.Outcome({ k = "expired", id = 2589, q = 5, at = NOW - 30, c = me })
    P.Outcome({ k = "expired", id = 2589, q = 5, at = NOW - 25, c = me })
    P.Outcome({ k = "cancelled", id = 2589, q = 5, at = NOW - 10, c = me })
    P.Outcome({ k = "sold", id = 818, q = 1, u = 50, at = NOW - 5, c = me })
    local rows, tot = G.Accounting(0, NOW, me)
    local r = rows[1]
    assert(r.id == 2589 and r.posted == 4 and r.sold == 1 and r.expired == 2 and r.cancelled == 1 and r.dep == 240 and r.fees == 300, tostring(r.posted))
    assert(math.abs(r.through - 0.25) < 1e-9, "sold / (sold + expired + cancelled)")
    assert(rows[2].id == 818 and rows[2].posted == 0 and rows[2].through == 1)
    assert(tot.posted == 4 and tot.sold == 2 and tot.expired == 2 and tot.cancelled == 1 and tot.dep == 240 and tot.fees == 300 and math.abs(tot.through - 0.4) < 1e-9)
    local all = G.Accounting(0, NOW)
    assert(all[1].posted == 5, "all characters")
    assert(G.Accounting(NOW - 1, NOW)[1] == nil, "nothing in an empty range")
end

function T.test_csv_of_sales_and_buys()
    local ns, G = ahSetup()
    local me = G.Me()
    G.Bought({ id = 5, name = 'Ore, "rich"', q = 3, paid = 300, at = NOW - 60, c = me })
    ns.PriceHistory.Outcome({ k = "sold", id = 2589, name = "Linen Cloth", q = 2, u = 100, at = NOW - 30, money = 190, c = me })
    G.VendorSale(818, 1, 25, NOW - 10, me)
    local csv = G.CSV(0, NOW, me, function(id) return id == 818 and "Tigerseye" or nil end)
    local lines = {}
    for line in csv:gmatch("[^\n]+") do lines[#lines + 1] = line end
    assert(lines[1] == "type,date,character,itemID,item,quantity,each,total", lines[1])
    assert(#lines == 4, csv)
    assert(lines[2]:match('^bought,%d%d%d%d%-%d%d%-%d%d %d%d:%d%d,' .. me:gsub("%-", "%%-") .. ',5,"Ore, ""rich""",3,100,300$'), lines[2])
    assert(lines[3]:match(',2589,Linen Cloth,2,95,190$') and lines[3]:find("^sold,"), lines[3])
    assert(lines[4]:match('^vendor,.*,818,Tigerseye,1,25,25$'), lines[4])
    assert(select(2, G.CSV(0, NOW, "Alt-Realm"):gsub("\n", "")) == 0, "only the header for another character")
end

function T.test_ledger_auctions_john_tool()
    local ns, G = ahSetup()
    G.RegisterTools()
    local me, l = G.Me(), G.DB()
    l.posts[1] = { t = NOW - 60, c = me, id = 2589, q = 5, dep = 60 }
    l.posts[2] = { t = NOW - 50, c = "Alt-Realm", id = 2589, q = 5, dep = 9999 }
    l.cancels[1] = { t = NOW - 20, c = me, id = 2589, fee = 300 }
    ns.PriceHistory.Outcome({ k = "expired", id = 2589, q = 5, at = NOW - 30, c = me })
    local r = ns.Tools.Call("ledger.auctions", { range = "today" })
    assert(r.ok and r.r.posted == 1 and r.r.expired == 1 and r.r.deposits == 60 and r.r.cancelFees == 300 and r.r.through == 0, r.err)
    assert(r.r.items[1].id == 2589 and r.r.items[1].posted == 1)
    local res = ns.Tools.RunAll({ { name = "ledger.auctions", args = { range = "all" } } })
    assert(res[1].r ~= "too big", "fits the strip")
    local o = false
    ns.UI = { Open = function() o = true end }
    assert(ns.Tools.Call("ledger.open", { tab = "auctions" }).ok and o)
end

return T
