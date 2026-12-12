-- TorporSim: the gold ledger (owner 2026-12-09): where gold came from and went, mailbox visits, what you bought, and profit by
-- method (crafted / flipped / vendored / farmed / other) with each item's provenance (FIFO: looted, bought or crafted).
-- Layout and wording are our own; the tab set follows another addon's screenshots (patterns only, no code, text or sounds).
-- TorporSimDB.ledger:
--   ev     = raw money events {t, c = "Name-Realm", k = category, a = copper (positive)}, the last 14 days
--   days   = {[c] = {[local day] = {[category] = copper}}}, kept forever (a few categories per character-day)
--   bal    = {[c] = {[local day] = money at the end of that day}} (the TOTAL GOLD line)
--   visits = mailbox visits {t, c, total, src = {[category] = copper}, sales = {{id, name, q, a}}, expired, read}, newest 500
--            F364 adds: items = {[itemID] = count} (attachments taken, confirmed on MAIL_SUCCESS), byKind = {[mail kind] =
--            {n = gold takes, c = copper, q = items}} (G.Kind; "own" gold is listed but not in total), sent = {n, postage, money,
--            alts, items} (letters sent, confirmed on MAIL_SEND_SUCCESS), returned (letters sent back), left (letters still in the
--            mailbox at the last update), capLeft (of those, the ones over the 50 shown), held (ns.Mailbox's stranger hold, when built)
--   bought = auction buys {t, c, id, name, q, paid} (from the "Auction won" invoices), newest 2,000
--   vsales = vendor sales {t, c, id, q, a, m, cost}, newest 2,000
--   runs   = F169 paid runs {t, c, who = customer name (PRIVATE: this machine only, never sent, never to John), a = copper, note}, newest 300
--   lots   = {[id] = {{s = "loot" | "bought" | "crafted", q, u = unit cost | nil, p = profession}}}: FIFO provenance per item
--   posts  = F374 auctions put up {t, c, id, q, dep = the deposit computed at the post | nil}, on AUCTION_HOUSE_AUCTION_CREATED, newest 2,000
--   cancels = F374 auctions taken down here {t, c, id, fee = GetCancelCost read at the cancel}, on AUCTION_CANCELED, newest 2,000
-- Money: PLAYER_MONEY deltas, attributed by what is open or just happened (G.Attribute): merchant (repair after RepairAllItems),
-- quest turn-in, loot money, trade, flight map, trainer, mailbox (money taken: auction sale vs other by the mail; postage/COD),
-- auction house (deposit after posting, else a buy). Anything else: Other. Gold mailed between your own characters (sender or
-- recipient is one of yours) is neither income nor spending.
-- Chat lines (loot, "You create:") are the client's global strings, else English. ponytail: other locales without the globals
-- record no loot/craft provenance (sales then show "no cost known").
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local G = {}
ns.Ledger = G

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
G.KEEP_DAYS, G.VISITS_MAX, G.LIST_MAX, G.LOTS_MAX, G.RUNS_MAX = 14, 500, 2000, 40, 300
G.KEEP_RUN_DAYS = 180
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function date(fmt, t) return (_G.date or os.date)(fmt, t) end

G.IN = { { "vendor", "Vendor sales" }, { "auction", "Auction sales" }, { "quest", "Quests" }, { "mail", "Mail" }, { "loot", "Loot" },
    { "trade", "Trades" }, { "otherIn", "Other" } }
G.OUT = { { "training", "Training" }, { "postage", "Mail (postage and COD)" }, { "ahbuy", "Auction buys" }, { "vendorbuy", "Vendor buys" },
    { "repair", "Repairs" }, { "flight", "Flights" }, { "deposit", "Auction deposits" }, { "cancel", "Auction cancel fees" },
    { "otherOut", "Other" } }
G.ISIN = {}
for _, c in ipairs(G.IN) do G.ISIN[c[1]] = true end
G.COLOR = { vendor = { 0.62, 0.66, 0.74 }, auction = { 0.94, 0.73, 0.22 }, quest = { 0.40, 0.70, 1.00 }, mail = { 0.75, 0.55, 0.95 },
    loot = { 0.30, 0.86, 0.42 }, trade = { 0.30, 0.80, 0.80 }, otherIn = { 0.55, 0.55, 0.55 },
    training = { 0.40, 0.70, 1.00 }, postage = { 0.75, 0.55, 0.95 }, ahbuy = { 0.94, 0.53, 0.12 }, vendorbuy = { 0.62, 0.66, 0.74 },
    repair = { 0.86, 0.30, 0.30 }, flight = { 0.30, 0.80, 0.80 }, deposit = { 0.80, 0.65, 0.30 }, cancel = { 0.70, 0.40, 0.20 }, otherOut = { 0.45, 0.45, 0.45 },
    refund = { 0.55, 0.55, 0.55 }, own = { 0.30, 0.80, 0.80 }, player = { 0.75, 0.55, 0.95 }, system = { 0.40, 0.70, 1.00 } } -- F364 kind groups

---------------------------------------------------------------- store
function G.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ledger) ~= "table" then d.ledger = {} end
    local l = d.ledger
    for _, k in ipairs({ "ev", "days", "bal", "visits", "bought", "vsales", "lots", "runs", "chars", "opt", "posts", "cancels" }) do if type(l[k]) ~= "table" then l[k] = {} end end
    if l.opt.popup == nil then l.opt.popup = true end
    if l.opt.sound == nil then l.opt.sound = true end
    return l
end
local function realm() return pc(_G.GetRealmName) or "?" end
function G.Me()
    local n, r = pc(_G.UnitFullName, "player")
    return (n or pc(_G.UnitName, "player") or "?") .. "-" .. ((r and r ~= "") and r or realm())
end
-- local calendar day number (the "Today" range is the player's day, not UTC)
local tzCache = {}
function G.TZ(t)
    local h = floor(t / 3600)
    if tzCache[h] then return tzCache[h] end
    local l, u = date("*t", t), date("!*t", t)
    local off = (l.hour - u.hour) * 3600 + (l.min - u.min) * 60
    if l.year ~= u.year then off = off + (l.year > u.year and DAY or -DAY)
    elseif l.yday ~= u.yday then off = off + (l.yday > u.yday and DAY or -DAY) end
    tzCache[h] = off
    return off
end
function G.Day(t) return floor((t + G.TZ(t)) / DAY) end
function G.DayStart(d) local t = d * DAY; return t - G.TZ(t) end

-- your characters: everyone the addon has seen (Chars.lua's list + the ledger's own), by "Name-Realm" and by bare name
function G.IsOwn(name)
    if type(name) ~= "string" or name == "" then return false end
    local l = G.DB()
    local base = name:match("^[^-]+")
    local function test(k) local b = tostring(k):match("^[^-]+"); return k == name or (not name:find("-", 1, true) and b == base) end
    for k in pairs(l.chars) do if test(k) then return true end end
    for k in pairs(type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}) do if test(k) then return true end end
    return false
end

---------------------------------------------------------------- money attribution (pure; ctx is the event state)
-- ctx: merchant, trade, taxi, trainer, mailbox, ah (windows open) and times of the last repair, quest, loot money, auction post,
-- own-character send; mailQ = money taken from mails, in order {money, kind = "auction" | "own" | "mail", sale}.
-- -> category ("own" = between your characters: not counted), the matching mail entry
local function recent(x, t) return x and t - x <= 3 end
function G.Attribute(delta, ctx, t)
    if not delta or delta == 0 then return nil end
    if delta > 0 then
        if ctx.mailbox then
            local q, pick = ctx.mailQ or {}, nil
            for i, m in ipairs(q) do if m.money == delta then pick = table.remove(q, i); break end end
            if not pick and #q > 0 then pick = table.remove(q, 1) end
            if pick then return pick.kind == "auction" and "auction" or pick.kind == "own" and "own" or "mail", pick end
            return "mail"
        end
        if ctx.trade then return "trade" end
        if recent(ctx.quest, t) then return "quest" end
        if recent(ctx.loot, t) then return "loot" end
        if ctx.merchant then return "vendor" end
        return "otherIn"
    end
    if ctx.mailbox then return recent(ctx.sendOwn, t) and "own" or "postage" end
    if ctx.merchant then return recent(ctx.repair, t) and "repair" or "vendorbuy" end
    if ctx.taxi then return "flight" end
    if ctx.trainer then return "training" end
    if ctx.ah then
        local c, p = recent(ctx.cancel, t), recent(ctx.post, t)
        if c and (not p or ctx.cancel >= ctx.post) then return "cancel" end -- F374: GetCancelCost's fee
        return p and "deposit" or "ahbuy"
    end
    return "otherOut"
end

-- one money event: raw (14 days) + the day's total; own-character transfers are left out
function G.Record(cat, amt, t, c)
    if not cat or cat == "own" or not amt or amt <= 0 then return end
    local l = G.DB()
    c = c or G.Me()
    l.ev[#l.ev + 1] = { t = t, c = c, k = cat, a = amt }
    local cut, drop = t - G.KEEP_DAYS * DAY, 0
    while l.ev[drop + 1] and l.ev[drop + 1].t < cut do drop = drop + 1 end
    if drop > 0 then local keep = {}; for i = drop + 1, #l.ev do keep[#keep + 1] = l.ev[i] end; l.ev = keep end
    local dc = l.days[c] or {}; l.days[c] = dc
    local d = G.Day(t)
    local e = dc[d] or {}; dc[d] = e
    e[cat] = (e[cat] or 0) + amt
end
-- a repair the guild bank paid (Sell.lua auto-repair, F040): no personal money moved, so it is an information row, not spend
function G.GuildRepair(amt, t, c)
    amt = num(amt)
    if not amt or amt <= 0 then return end
    local l = G.DB()
    l.guildRepair = type(l.guildRepair) == "table" and l.guildRepair or {}
    table.insert(l.guildRepair, { t = t or now(), c = c or G.Me(), a = amt })
    while #l.guildRepair > 200 do table.remove(l.guildRepair, 1) end
end
-- guild-paid repairs in [from, to] -> copper
function G.GuildRepaired(from, to, char)
    local n = 0
    for _, e in ipairs(type(G.DB().guildRepair) == "table" and G.DB().guildRepair or {}) do
        if e.t >= (from or 0) and e.t <= (to or math.huge) and (not char or e.c == char) then n = n + (num(e.a) or 0) end
    end
    return n
end
function G.Balance(money, t, c)
    if not num(money) then return end
    local l = G.DB()
    c = c or G.Me()
    l.chars[c] = true
    local b = l.bal[c] or {}; l.bal[c] = b
    b[G.Day(t)] = money
end

---------------------------------------------------------------- ranges and totals
G.RANGES = { { "session", "Session" }, { "today", "Today" }, { "7d", "7d" }, { "30d", "30d" }, { "3m", "3m" }, { "year", "Year" }, { "all", "All" }, { "pick", "Pick dates" } }
-- -> from, to (unix). pick = {from, to} (unix days start/end)
function G.Bounds(key, t, session, pick)
    t = t or now()
    local today = G.DayStart(G.Day(t))
    if key == "session" then return session or today, t end
    if key == "today" then return today, t end
    if key == "7d" then return today - 6 * DAY, t end
    if key == "30d" then return today - 29 * DAY, t end
    if key == "3m" then return today - 89 * DAY, t end
    if key == "year" then return today - 364 * DAY, t end
    if key == "pick" and type(pick) == "table" and pick[1] then return pick[1], pick[2] or t end
    return 0, t
end
-- "2026-12-01" -> unix start of that local day
function G.ParseDate(s)
    local y, m, d = tostring(s or ""):match("^%s*(%d%d%d%d)%-(%d%d?)%-(%d%d?)%s*$")
    if not y then return nil end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    -- days since 1970-01-01 of a civil date (H. Hinnant's days_from_civil)
    if m <= 2 then y = y - 1 end
    local era = floor(y / 400)
    local yoe = y - era * 400
    local doy = floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    return G.DayStart(era * 146097 + yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy - 719468)
end
local function inScope(c, char) return not char or c == char end
-- -> {in = {[cat] = copper}, out = {...}, inSum, outSum, net, perDay = {[day] = {[cat] = copper}}, days = sorted day list}
-- Session (from inside the last 14 days, not on a day edge): the raw events; else the day totals
function G.Totals(from, to, char, exact)
    local l = G.DB()
    local r = { ["in"] = {}, out = {}, inSum = 0, outSum = 0, perDay = {} }
    local function add(cat, a, d)
        local side = G.ISIN[cat] and r["in"] or r.out
        side[cat] = (side[cat] or 0) + a
        if G.ISIN[cat] then r.inSum = r.inSum + a else r.outSum = r.outSum + a end
        local pd = r.perDay[d] or {}; r.perDay[d] = pd
        pd[cat] = (pd[cat] or 0) + a
    end
    if exact then
        for _, e in ipairs(l.ev) do if e.t >= from and e.t <= to and inScope(e.c, char) then add(e.k, e.a, G.Day(e.t)) end end
    else
        local d0, d1 = G.Day(from), G.Day(to)
        for c, dc in pairs(l.days) do
            if inScope(c, char) then for d, e in pairs(dc) do if d >= d0 and d <= d1 then for cat, a in pairs(e) do add(cat, a, d) end end end end
        end
    end
    r.net = r.inSum - r.outSum
    r.days = {}
    for d in pairs(r.perDay) do r.days[#r.days + 1] = d end
    table.sort(r.days)
    return r
end
-- the TOTAL GOLD line: {day, copper} for each day from..to, each character's last known balance carried forward
function G.GoldLine(from, to, char)
    local l = G.DB()
    local d0, d1 = G.Day(from), G.Day(to)
    local out = {}
    local chars = {}
    for c, b in pairs(l.bal) do if inScope(c, char) then chars[#chars + 1] = b end end
    if #chars == 0 then return out end
    local first
    for _, b in ipairs(chars) do for d in pairs(b) do if not first or d < first then first = d end end end
    d0 = max(d0, first or d1)
    if d1 - d0 > 400 then d0 = d1 - 400 end -- ponytail: a year+ of daily points is plenty for a line 600 px wide
    for d = d0, d1 do
        local sum, any = 0, false
        for _, b in ipairs(chars) do
            local v
            for k = d, (first or d) , -1 do if b[k] then v = b[k]; break end end
            if v then sum, any = sum + v, true end
        end
        if any then out[#out + 1] = { day = d, v = sum } end
    end
    return out
end

---------------------------------------------------------------- provenance (FIFO per item)
function G.AddLot(id, src, q, u, prof)
    id, q = num(id), num(q)
    if not id or not q or q <= 0 then return end
    local l = G.DB()
    local lots = l.lots[id] or {}; l.lots[id] = lots
    local last = lots[#lots]
    if last and last.s == src and last.u == u and last.p == prof then last.q = last.q + q
    else lots[#lots + 1] = { s = src, q = q, u = u, p = prof } end
    while #lots > G.LOTS_MAX do table.remove(lots, 1) end
end
local METHOD = { loot = "farmed", bought = "flipped", crafted = "crafted" }
-- takes q units, oldest first -> {m = method of most of them, cost = copper (nil when any unit has no known cost), prof}
function G.Take(id, q)
    id, q = num(id), num(q) or 1
    local lots = id and G.DB().lots[id] or {}
    local left, cost, known, by = q, 0, true, {}
    local prof
    while left > 0 and lots[1] do
        local x = lots[1]
        local n = min(left, x.q)
        x.q, left = x.q - n, left - n
        by[x.s] = (by[x.s] or 0) + n
        if x.u then cost = cost + x.u * n else known = false end
        if x.s == "crafted" then prof = prof or x.p end
        if x.q <= 0 then table.remove(lots, 1) end
    end
    if left > 0 then known = false; by.none = (by.none or 0) + left end
    local best, bn = "none", -1
    for s, n in pairs(by) do if n > bn or (n == bn and s < best) then best, bn = s, n end end
    return { m = METHOD[best] or "other", cost = known and floor(cost + 0.5) or nil, prof = best == "crafted" and prof or nil }
end

-- an "Auction won" invoice (PriceHistory.ReadMail): a buy and a lot at what was paid
function G.Bought(r)
    if type(r) ~= "table" then return end
    local l = G.DB()
    local q = num(r.q) or 1
    l.bought[#l.bought + 1] = { t = r.at or now(), c = r.c or G.Me(), id = r.id, name = r.name, q = q, paid = num(r.paid) or 0 }
    while #l.bought > G.LIST_MAX do table.remove(l.bought, 1) end
    if r.id then G.AddLot(r.id, "bought", q, floor((num(r.paid) or 0) / q + 0.5)) end
    -- F391: a buy marked "to disenchant" keeps its cost for the bought-and-broken profit
    local DE = ns.Disenchant
    if r.id and DE and DE.OnBought then pcall(DE.OnBought, r.id, r.paid, q, r.at) end
end
function G.VendorSale(id, q, amt, t, c)
    local l = G.DB()
    local tk = G.Take(id, q)
    l.vsales[#l.vsales + 1] = { t = t or now(), c = c or G.Me(), id = num(id), q = num(q) or 1, a = num(amt) or 0, m = "vendored", cost = tk.cost }
    while #l.vsales > G.LIST_MAX do table.remove(l.vsales, 1) end
end

---------------------------------------------------------------- sales (AH from PriceHistory + vendor), aggregates
-- -> {t, c, id, name, q, gross, net, m, prof, cost, kind = "ah" | "vendor", r = the record}, oldest first
G.CUT = 0.05
function G.Sales(from, to, char)
    local out = {}
    local P = ns.PriceHistory
    for _, x in ipairs(P and P.DB().sales or {}) do
        if x.k == "sold" and x.at >= from and x.at <= to and inScope(x.c, char) then
            local q = x.q or 1
            local gross = (x.u or 0) * q
            out[#out + 1] = { t = x.at, c = x.c, id = x.id, name = x.name, q = q, gross = gross, net = num(x.money) or floor(gross * (1 - G.CUT) + 0.5),
                m = x.m or "other", prof = x.prof, cost = x.cost, kind = "ah", r = x }
        end
    end
    for _, x in ipairs(G.DB().vsales) do
        if x.t >= from and x.t <= to and inScope(x.c, char) then
            out[#out + 1] = { t = x.t, c = x.c, id = x.id, q = x.q, gross = x.a, net = x.a, m = "vendored", cost = x.cost, kind = "vendor", r = x }
        end
    end
    table.sort(out, function(a, b) return a.t < b.t end)
    return out
end
local function key(s) return s.id or s.name or "?" end

-- profit by method: groups (one per crafting profession, Flipped, Vendored, Farmed, Other) with item rows
G.METHODS = { { "flipped", "Flipped" }, { "vendored", "Vendored" }, { "farmed", "Farmed" }, { "other", "Other sales" } }
function G.ByMethod(sales)
    local groups, gi = {}, {}
    local tot = { ["in"] = 0, cost = 0, profit = 0, noCost = 0, n = #sales, crafted = 0, flipped = 0, vendored = 0, farmed = 0, other = 0 }
    for _, s in ipairs(sales) do
        local gk = s.m == "crafted" and ("prof:" .. tostring(s.prof or "?")) or s.m
        local g = gi[gk]
        if not g then
            local label = s.m == "crafted" and tostring(s.prof or "Crafted") or nil
            for _, m in ipairs(G.METHODS) do if m[1] == gk then label = m[2] end end
            g = { key = gk, label = label or gk, m = s.m, n = 0, ["in"] = 0, cost = 0, profit = 0, items = {}, ii = {} }
            gi[gk] = g; groups[#groups + 1] = g
        end
        local it = g.ii[key(s)]
        if not it then it = { id = s.id, name = s.name, n = 0, ["in"] = 0, cost = 0, profit = 0, noCost = 0 }; g.ii[key(s)] = it; g.items[#g.items + 1] = it end
        local p = s.net - (s.cost or 0)
        for _, x in ipairs({ g, it }) do x.n, x["in"], x.cost, x.profit = x.n + s.q, x["in"] + s.net, x.cost + (s.cost or 0), x.profit + p end
        if not s.cost then it.noCost = it.noCost + 1; tot.noCost = tot.noCost + 1 end
        tot["in"], tot.cost, tot.profit = tot["in"] + s.net, tot.cost + (s.cost or 0), tot.profit + p
        local mk = tot[s.m] and s.m or "other"
        tot[mk] = tot[mk] + p
    end
    local order = { flipped = 2, vendored = 3, farmed = 4, other = 5 }
    table.sort(groups, function(a, b)
        local oa, ob = order[a.key] or 1, order[b.key] or 1
        if oa ~= ob then return oa < ob end
        return a.label < b.label
    end)
    for _, g in ipairs(groups) do table.sort(g.items, function(a, b) return a.profit > b.profit end); g.ii = nil end
    return groups, tot
end
-- one item's income by method (the Stats page's "Last 30 Days by Method")
function G.ItemByMethod(id, from, to)
    local out = { crafted = { n = 0, ["in"] = 0 }, flipped = { n = 0, ["in"] = 0 }, farmed = { n = 0, ["in"] = 0 }, vendored = { n = 0, ["in"] = 0 }, other = { n = 0, ["in"] = 0 } }
    for _, s in ipairs(G.Sales(from, to or now())) do
        if s.id == id then local o = out[s.m] or out.other; o.n, o["in"] = o.n + s.q, o["in"] + s.net end
    end
    return out
end

-- by item: {rank, id, name, sold (qty), sales (count), in, each, last}, by income
function G.ByItem(sales)
    local rows, ix = {}, {}
    for _, s in ipairs(sales) do
        local r = ix[key(s)]
        if not r then r = { id = s.id, name = s.name, sold = 0, sales = 0, ["in"] = 0, last = 0 }; ix[key(s)] = r; rows[#rows + 1] = r end
        r.sold, r.sales, r["in"], r.last = r.sold + s.q, r.sales + 1, r["in"] + s.net, max(r.last, s.t)
    end
    table.sort(rows, function(a, b) if a["in"] ~= b["in"] then return a["in"] > b["in"] end return (a.id or 0) < (b.id or 0) end)
    for i, r in ipairs(rows) do r.rank, r.each = i, r.sold > 0 and r["in"] / r.sold or 0 end
    return rows
end

-- bought: rows and the cards (spent, items bought in N buys, most bought)
function G.BoughtRows(from, to, char, query, nameOf)
    local rows, by = {}, {}
    local s = { spent = 0, items = 0, buys = 0 }
    query = (query or ""):lower()
    for _, b in ipairs(G.DB().bought) do
        if b.t >= from and b.t <= to and inScope(b.c, char) then
            local n = (nameOf and b.id and nameOf(b.id)) or b.name or ("#" .. tostring(b.id))
            if query == "" or tostring(n):lower():find(query, 1, true) then
                rows[#rows + 1] = { t = b.t, c = b.c, id = b.id, name = n, q = b.q, paid = b.paid, each = b.q > 0 and b.paid / b.q or 0 }
                s.spent, s.items, s.buys = s.spent + b.paid, s.items + b.q, s.buys + 1
                local k = b.id or n
                by[k] = by[k] or { id = b.id, name = n, q = 0 }
                by[k].q = by[k].q + b.q
            end
        end
    end
    for _, x in pairs(by) do if not s.most or x.q > s.most.q then s.most = x end end
    table.sort(rows, function(a, b) return a.t > b.t end)
    return rows, s
end

---------------------------------------------------------------- mailbox visits
function G.VisitStart(t, c)
    G.visit = { t = t or now(), c = c or G.Me(), total = 0, src = {}, sales = {}, expired = 0, read = 0, items = {}, byKind = {}, returned = 0 }
    return G.visit
end
local function kindRow(v, mk) local b = v.byKind[mk] or { n = 0, c = 0, q = 0 }; v.byKind[mk] = b; return b end
-- mk = the mail's kind (G.Kind), when known
function G.VisitMoney(cat, amt, sale, mk)
    local v = G.visit
    if not v or not cat then return end
    if mk and v.byKind then local b = kindRow(v, mk); b.n, b.c = b.n + 1, b.c + amt end
    if cat == "own" then return end
    v.total = v.total + amt
    v.src[cat] = (v.src[cat] or 0) + amt
    if cat == "auction" and sale then v.sales[#v.sales + 1] = { id = sale.id, name = sale.name, q = sale.q or 1, a = amt } end
end
-- ends the visit: kept when it brought anything in or ended any auction -> the visit
function G.VisitEnd()
    local v = G.visit
    G.visit = nil
    if not v or (v.total <= 0 and #v.sales == 0 and v.expired == 0 and not next(v.items or {}) and not v.sent and (v.returned or 0) == 0) then return nil end
    local l = G.DB()
    l.visits[#l.visits + 1] = v
    while #l.visits > G.VISITS_MAX do table.remove(l.visits, 1) end
    return v
end
function G.Best(v)
    local b
    for _, s in ipairs(v and v.sales or {}) do if not b or s.a > b.a then b = s end end
    return b
end
-- visits in range, newest first; best = the biggest haul (flagged); footer numbers
function G.Visits(from, to, char)
    local rows, best, total = {}, nil, 0
    for _, v in ipairs(G.DB().visits) do
        if v.t >= from and v.t <= to and inScope(v.c, char) then
            rows[#rows + 1] = v
            total = total + v.total
            if not best or v.total > best.total then best = v end
        end
    end
    table.sort(rows, function(a, b) return a.t > b.t end)
    for _, v in ipairs(rows) do v.isBest = (v == best) or nil end
    return rows, { n = #rows, total = total, best = best }
end
-- the "Everything" panel over a range (AH outcomes + visits)
function G.Everything(from, to, char)
    local P = ns.PriceHistory
    local e = { sold = 0, expired = 0, cancelled = 0, gross = 0, takenIn = 0, cut = 0, profit = 0, costed = 0, sales = 0, items = 0, read = 0 }
    local seen = {}
    for _, x in ipairs(P and P.DB().sales or {}) do
        if x.at >= from and x.at <= to and inScope(x.c, char) then
            if x.k == "sold" then
                local q = x.q or 1
                local gross = (x.u or 0) * q
                local net = num(x.money) or floor(gross * (1 - G.CUT) + 0.5)
                e.sold, e.sales = e.sold + q, e.sales + 1
                e.takenIn, e.cut, e.gross = e.takenIn + net, e.cut + max(0, gross - net), e.gross + gross
                e.profit = e.profit + net - (x.cost or 0)
                if x.cost then e.costed = e.costed + 1 end
                local k = x.id or x.name
                if k and not seen[k] then seen[k] = true; e.items = e.items + 1 end
            elseif x.k == "expired" then e.expired = e.expired + 1
            elseif x.k == "cancelled" then e.cancelled = e.cancelled + 1 end
        end
    end
    local ended = e.sales + e.expired
    e.pct = ended > 0 and e.sales / ended or nil
    e.avg = e.sales > 0 and e.takenIn / e.sales or nil
    for _, v in ipairs(G.DB().visits) do if v.t >= from and v.t <= to and inScope(v.c, char) then e.read = e.read + (v.read or 0) end end
    return e
end
-- F057: pace, burn, AH fees over a range (one character or all) -> {secs, days, inSum, outSum, net, mailIn, perHour, burnHour,
-- perDay, burnDay, gross, cut, deposits, fees, feePct, lost}. perHour/burnHour only for exact (session) ranges of 5 min+, perDay/burnDay
-- only for day ranges, and perHour leaves mailbox money (auction sales, mail) out: a mailbox visit is not this hour's earning. Days count from the first
-- recorded day when the range starts before it. lost = expired + cancelled auctions (their deposit is gone).
G.MAILIN = { "auction", "mail" }
function G.Pace(from, to, char, exact)
    local tt = G.Totals(from, to, char, exact)
    local p = { secs = max(0, to - from), inSum = tt.inSum, outSum = tt.outSum, net = tt.net, mailIn = 0 }
    for _, k in ipairs(G.MAILIN) do p.mailIn = p.mailIn + (tt["in"][k] or 0) end
    if exact and p.secs >= 300 then
        p.perHour = floor((p.net - p.mailIn) * 3600 / p.secs + 0.5)
        p.burnHour = floor(p.outSum * 3600 / p.secs + 0.5)
    end
    local l, d1 = G.DB(), G.Day(to)
    local first = tt.days[1] or d1 -- the first recorded day: a login (balance) or a money event, any time before
    for _, src in ipairs({ l.bal, l.days }) do
        for c, dd in pairs(src) do if inScope(c, char) then for d in pairs(dd) do if d < first then first = d end end end end
    end
    p.days = max(1, d1 - max(G.Day(from), first) + 1)
    if not exact then p.perDay, p.burnDay = floor(p.net / p.days + 0.5), floor(p.outSum / p.days + 0.5) end -- a session's net is not a day's
    local e = G.Everything(from, to, char)
    p.gross, p.cut, p.deposits, p.cancelFees, p.lost = e.gross, e.cut, tt.out.deposit or 0, tt.out.cancel or 0, e.expired + e.cancelled
    p.fees = p.cut + p.deposits + p.cancelFees
    p.feePct = p.gross > 0 and p.fees / p.gross or nil
    return p
end
-- seconds until `toGo` copper at this pace (gold/hour first, else per day); 0 when there; nil when not earning
function G.GoalEta(toGo, pace)
    toGo = num(toGo) or 0
    if toGo <= 0 then return 0 end
    if pace.perHour then return pace.perHour > 0 and floor(toGo / pace.perHour * 3600 + 0.5) or nil end
    if pace.perDay and pace.perDay > 0 then return floor(toGo / pace.perDay * DAY + 0.5) end
end
-- the first unmet gold goal (Butler's list: class spells, training, riding) -> {label, toGo, eta} | nil
function G.NextGoal(pace)
    local B = ns.Butler
    local goals = B and B.ReadGoals and pc(B.ReadGoals)
    if type(goals) ~= "table" or not B.Goals then return nil end
    for _, g in ipairs((B.Goals(num(pc(_G.GetMoney)) or 0, goals))) do
        if not g.ready then return { label = g.label, toGo = g.toGo, eta = G.GoalEta(g.toGo, pace) } end
    end
end
-- F374: per item over a range: posted (our posts), sold / expired / cancelled (PriceHistory's outcomes, counted per auction),
-- sell-through = sold / (sold + expired + cancelled), deposits and cancel fees -> rows (most auctions first), totals
function G.Accounting(from, to, char)
    local rows, ix = {}, {}
    local tot = { posted = 0, sold = 0, expired = 0, cancelled = 0, dep = 0, fees = 0 }
    local function row(id, name)
        local k = id or name or "?"
        local r = ix[k]
        if not r then r = { id = id, name = name, posted = 0, sold = 0, expired = 0, cancelled = 0, dep = 0, fees = 0 }; ix[k] = r; rows[#rows + 1] = r end
        return r
    end
    local function add(r, f, n) r[f] = r[f] + n; tot[f] = tot[f] + n end
    local l = G.DB()
    for _, x in ipairs(l.posts) do if x.t >= from and x.t <= to and inScope(x.c, char) then local r = row(x.id); add(r, "posted", 1); add(r, "dep", num(x.dep) or 0) end end
    for _, x in ipairs(l.cancels) do if x.t >= from and x.t <= to and inScope(x.c, char) then add(row(x.id), "fees", num(x.fee) or 0) end end
    local P = ns.PriceHistory
    for _, x in ipairs(P and P.DB().sales or {}) do
        if (x.k == "sold" or x.k == "expired" or x.k == "cancelled") and x.at >= from and x.at <= to and inScope(x.c, char) then add(row(x.id, x.name), x.k, 1) end
    end
    local function through(r) local n = r.sold + r.expired + r.cancelled; return n > 0 and r.sold / n or nil end
    for _, r in ipairs(rows) do r.through = through(r) end
    tot.through = through(tot)
    local function size(r) return r.posted + r.sold + r.expired + r.cancelled end
    table.sort(rows, function(a, b) if size(a) ~= size(b) then return size(a) > size(b) end return tostring(a.id or a.name) < tostring(b.id or b.name) end)
    return rows, tot
end
-- F374: sales and buys over a range as CSV text for the copy box (no file write): type, date, character, itemID, item, quantity,
-- each, total (copper; sales net of the AH cut). nameOf(id) names items the records do not.
local function csvField(v)
    v = tostring(v == nil and "" or v)
    if v:find("^[=+%-@\t\r]") then v = "'" .. v end -- REVIEW.md: no spreadsheet formulas from names
    if v:find('[,"\n\r]') then v = '"' .. v:gsub('"', '""') .. '"' end
    return v
end
function G.CSV(from, to, char, nameOf)
    local list = {}
    for _, b in ipairs(G.DB().bought) do
        if b.t >= from and b.t <= to and inScope(b.c, char) then list[#list + 1] = { t = b.t, k = "bought", c = b.c, id = b.id, name = b.name, q = b.q, a = b.paid } end
    end
    for _, s in ipairs(G.Sales(from, to, char)) do
        list[#list + 1] = { t = s.t, k = s.kind == "vendor" and "vendor" or "sold", c = s.c, id = s.id, name = s.name, q = s.q, a = s.net }
    end
    table.sort(list, function(a, b) return a.t < b.t end)
    local out = { "type,date,character,itemID,item,quantity,each,total" }
    for _, x in ipairs(list) do
        local q, a = num(x.q) or 1, num(x.a) or 0
        local name = (nameOf and x.id and nameOf(x.id)) or x.name or ""
        out[#out + 1] = table.concat({ x.k, date("%Y-%m-%d %H:%M", x.t), csvField(x.c), x.id and string.format("%.0f", x.id) or "", csvField(name),
            string.format("%.0f", q), string.format("%.0f", q > 0 and floor(a / q + 0.5) or 0), string.format("%.0f", a) }, ",")
    end
    return table.concat(out, "\n")
end
function G.Chars()
    local l, set, out = G.DB(), {}, {}
    for c in pairs(l.chars) do set[c] = true end
    for c in pairs(l.days) do set[c] = true end
    for c in pairs(set) do out[#out + 1] = c end
    table.sort(out)
    return out
end

-- F364: a visit's gold by kind group, biggest first -> {{key, label, c}}; "own" (from your characters) is listed, never income
G.KIND_GROUP = { ah_sold = "auction", ah_outbid = "refund", ah_cancelled = "refund", ah_expired = "refund", ah_won = "refund", own = "own",
    system = "system", gm = "system", cod_paid = "cod" }
G.GROUPS = { { "auction", "Auction sales" }, { "cod", "COD payments" }, { "refund", "Auction refunds" }, { "own", "From your characters" }, { "player", "From players" },
    { "system", "System" } }
function G.GoldByKind(v)
    local by, out = {}, {}
    for mk, b in pairs(v and v.byKind or {}) do
        if (b.c or 0) > 0 then local g = G.KIND_GROUP[mk] or "player"; by[g] = (by[g] or 0) + b.c end
    end
    for _, g in ipairs(G.GROUPS) do if by[g[1]] then out[#out + 1] = { key = g[1], label = g[2], c = by[g[1]] } end end
    table.sort(out, function(a, b) return a.c > b.c end)
    return out
end
-- F403: the site's mail companion (Personal.lua export, John's ledger.mailbox): per visit gold by kind (AH sold, COD, player) and letters
-- left, newest MAIL_LIST first; letters with items or gold expiring within 3 days per character (Chars.ExpiringMail). Counts and copper
-- only: never a sender, subject or item. A visit from before F364 (no byKind) splits by its categories.
G.MAIL_LIST = 20
local function short(c) return (tostring(c or "?"):match("^[^-]+")) end
function G.MailSummary(from, to, char, nowT)
    local rows, s = G.Visits(from, to, char)
    local out = { visits = s.n, total = s.total, ah = 0, cod = 0, player = 0, list = {}, expiring = {} } -- ah/cod/player: every visit in the range
    for i, v in ipairs(rows) do
        local r = { ah = 0, cod = 0, player = 0 }
        if v.byKind then
            for _, g in ipairs(G.GoldByKind(v)) do
                local k = g.key == "auction" and "ah" or g.key
                if r[k] then r[k] = g.c end
            end
        else r.ah, r.player = (v.src or {}).auction or 0, (v.src or {}).mail or 0 end
        r.t, r.c, r.left = v.t, short(v.c), v.left
        out.ah, out.cod, out.player = out.ah + r.ah, out.cod + r.cod, out.player + r.player
        if i <= G.MAIL_LIST then out.list[i] = r end
    end
    local C = ns.Chars
    if C and C.ExpiringMail then
        for _, e in ipairs(C.ExpiringMail(nowT)) do
            -- visits carry G.Me() ("First-Realm"); TorporSimDB.chars keys are ns.CharKey ("First Surname-Realm"): this character is e.mine
            if not char or e.key == char or (e.mine and char == G.Me()) then out.expiring[#out.expiring + 1] = { name = e.name, n = e.n } end
        end
    end
    return out
end
-- F364: a visit's items received, biggest stack first -> {{id, q}}
function G.VisitItems(v)
    local out = {}
    for id, q in pairs(v and v.items or {}) do out[#out + 1] = { id = id, q = q } end
    table.sort(out, function(a, b) if a.q ~= b.q then return a.q > b.q end return a.id < b.id end)
    return out
end

---------------------------------------------------------------- the popup's count-up (pure)
-- ease-out cubic from 0 to total over dur seconds; exactly total at the end
function G.CountUp(total, el, dur)
    dur = dur or 1.5
    if el >= dur then return total end
    local x = 1 - el / dur
    return floor(total * (1 - x * x * x))
end
-- a ticker: :Tick(dt) -> value; onDone runs once, right after the value reaches the total
function G.Counter(total, dur, onDone)
    local c = { el = 0, done = false, v = 0 }
    function c.Tick(dt)
        if c.done then return total end
        c.el = c.el + (dt or 0)
        c.v = G.CountUp(total, c.el, dur)
        if c.v == total and c.el >= (dur or 1.5) then c.done = true; if onDone then onDone() end end
        return c.v
    end
    return c
end
-- the coin sound once (a built-in game sound; off in the ledger's options)
G.SOUND = 120 -- SOUNDKIT.LOOT_WINDOW_COIN_SOUND
function G.Ding()
    if not G.DB().opt.sound then return false end
    local K = _G.SOUNDKIT
    pc(_G.PlaySound, (K and K.LOOT_WINDOW_COIN_SOUND) or G.SOUND, "SFX")
    return true
end

---------------------------------------------------------------- the client
local ctx = { mailQ = {} }
G.ctx = ctx
local money
local function pat(fmt, fallback)
    fmt = type(fmt) == "string" and fmt or fallback
    return "^" .. fmt:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)") .. "$"
end
local function linkId(s) return num(tostring(s or ""):match("item:(%d+)")) end
-- crafted cost per unit: the recipe's reagents at today's prices (Crafts' breakdown), and its profession
function G.CraftCost(id)
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    if not data then return nil end
    local ranks = CB.MyRanks and pc(CB.MyRanks)
    local env
    for pname, pd in pairs(data.profs or {}) do
        for _, rec in ipairs(pd.recipes or {}) do
            if rec.i == id then
                env = env or CB.Env(data, ranks)
                local b = CB.Breakdown(rec, pname, env, ranks)
                return (not b.partial and b.made > 0) and floor(b.cost / b.made + 0.5) or nil, pname
            end
        end
    end
end
-- a loot-channel line: loot -> lot "loot" (cost 0), "You create:" -> lot "crafted" at the mats' cost now
function G.LootLine(msg)
    if type(msg) ~= "string" then return end
    local tries = {
        { _G.LOOT_ITEM_SELF_MULTIPLE, "You receive loot: %sx%d.", "loot" }, { _G.LOOT_ITEM_SELF, "You receive loot: %s.", "loot" },
        { _G.LOOT_ITEM_CREATED_SELF_MULTIPLE, "You create: %sx%d.", "crafted" }, { _G.LOOT_ITEM_CREATED_SELF, "You create: %s.", "crafted" },
    }
    for _, x in ipairs(tries) do
        local link, n = msg:match(pat(x[1], x[2]))
        local id = link and linkId(link)
        if id then
            local q = num(n) or 1
            if x[3] == "crafted" then local u, prof = (G.craftCost or G.CraftCost)(id); G.AddLot(id, "crafted", q, u, prof)
            else G.AddLot(id, "loot", q, 0) end
            return x[3], id, q
        end
    end
end

-- F364: mail i's kind (spec mail-inbox.md section 2; the first match wins) -> cod | gm | ah_sold | ah_won | ah_expired | ah_cancelled |
-- ah_outbid | system | returned | own | player_gold | player_items | player_letter, or nil when the letter is gone
-- the mail's kind: Mailbox.lua's one classifier (F363); nil when the letter is gone or the engine is absent
function G.Kind(i)
    local MB = ns.Mailbox
    return MB and MB.KindOf and MB.KindOf(i) or nil
end

-- F364: items taken from the mail. The hook notes them; MAIL_SUCCESS writes them into the visit, MAIL_FAILED drops them.
-- G.takes = pending takes, oldest first; each is a letter's notes {{id, q, mk}}. MAIL_SUCCESS / MAIL_FAILED with an item ID settle
-- that item in the oldest take holding it; without an ID they settle the whole take. ponytail: the event order for AutoLootMailItem on Forever
-- is unprobed (P1); a nil-ID success after a money take confirms the letter's items before a later bag-full failure could drop one.
G.takes = {}
local function attachment(i, slot, mk)
    local _, id, _, q = pc(_G.GetInboxItem, i, slot)
    id = num(id)
    if id then return { id = id, q = num(q) or 1, mk = mk } end
end
function G.ItemTake(i, slot)
    local a = attachment(i, slot, G.Kind(i))
    if a then G.takes[#G.takes + 1] = { a } end
end
function G.LetterTake(i)
    local mk, take = G.Kind(i), {}
    for s = 1, num(_G.ATTACHMENTS_MAX_RECEIVE) or 16 do take[#take + 1] = attachment(i, s, mk) end
    if #take > 0 then G.takes[#G.takes + 1] = take end
end
local function gotItem(a)
    local v = G.visit
    if not v then return end
    v.items[a.id] = (v.items[a.id] or 0) + a.q
    if a.mk then local b = kindRow(v, a.mk); b.q = b.q + a.q end
end
function G.SettleTake(ok, id)
    id = num(id)
    -- an item ID settles that item in the oldest take holding it, so a take the client never answered cannot block later ones
    for t, take in ipairs(G.takes) do
        for k = #take, 1, -1 do
            local a = take[k]
            if not id or a.id == id then
                table.remove(take, k)
                if ok then gotItem(a) end
                if id then if #take == 0 then table.remove(G.takes, t) end return end
            end
        end
        if not id then if #take == 0 then table.remove(G.takes, t) end return end
    end
end

-- F364: a letter sent (post-hook SendMail): noted at the hook, counted on MAIL_SEND_SUCCESS, dropped on MAIL_FAILED
function G.SendNote(to)
    local m = num(pc(_G.GetSendMailMoney)) or 0
    local n = 0
    for s = 1, num(_G.ATTACHMENTS_MAX_SEND) or 12 do if pc(_G.GetSendMailItem, s) then n = n + 1 end end
    G.sending = { postage = max(0, (num(pc(_G.GetSendMailPrice)) or 0) - m), money = m, own = G.IsOwn(to), items = n }
end
function G.SendDone(ok)
    local s, v = G.sending, G.visit
    G.sending = nil
    if not (ok and s and v) then return end
    local x = v.sent or { n = 0, postage = 0, money = 0, alts = 0, items = 0 }
    v.sent = x
    x.n, x.postage, x.items = x.n + 1, x.postage + s.postage, x.items + s.items
    if s.own then x.alts = x.alts + s.money else x.money = x.money + s.money end
end
function G.Returned() if G.visit then G.visit.returned = (G.visit.returned or 0) + 1 end end
-- letters still in the mailbox (shown + the ones over the cap) and the stranger hold's count, at each inbox update
function G.InboxCount()
    local v = G.visit
    if not v then return end
    local shown, total = pc(_G.GetInboxNumItems)
    shown, total = num(shown), num(total)
    if shown then v.left = max(shown, total or 0); v.capLeft = max(0, (total or shown) - shown) end
    local MB = ns.Mailbox
    if MB and MB.HeldCount then v.held = num(pc(MB.HeldCount)) end
end

-- a mail about to give its money (TakeInboxMoney / AutoLootMailItem): what kind of money it is
function G.MailTake(i)
    local _, _, sender, subject, m = pc(_G.GetInboxHeaderInfo, i)
    m = num(m) or 0
    if G.visit then G.visit.read = G.visit.read + 1 end
    if m <= 0 then return end
    local inv, iname, _, _, _, _, _, _, _, count = pc(_G.GetInboxInvoiceInfo, i)
    local kind, sale = "mail", nil
    if inv == "seller" then
        kind = "auction"
        local _, link = pc(_G.GetItemInfo, iname or "")
        sale = { name = iname, q = num(count) or 1, id = linkId(link) }
    elseif G.IsOwn(sender) then kind = "own" end
    -- F403: a paid COD comes back as a player letter; its subject marks it (probe: COD_PAYMENT global on Forever, else the English)
    local MB, cod = ns.Mailbox, false
    if MB and MB.Pat and type(subject) == "string" then cod = subject:match(MB.Pat(_G.COD_PAYMENT, "COD Payment: %s")) ~= nil end
    ctx.mailQ[#ctx.mailQ + 1] = { money = m, kind = kind, sale = sale, subject = subject, mk = cod and "cod_paid" or G.Kind(i) }
end

function G.OnMoney(t)
    t = t or now()
    local m = num(pc(_G.GetMoney))
    if not m then return end
    if money then
        local delta = m - money
        local cat, mail = G.Attribute(delta, ctx, t)
        if cat then
            G.Record(cat, math.abs(delta), t)
            -- F169: only the accepted trade's exact gold, once, within a second of the window closing; a failure never skips the baseline
            local sl = ctx.settle
            ctx.settle = nil
            if cat == "trade" and delta > 0 and sl and sl.a == delta and math.abs(t - sl.t) <= 2 then pcall(G.RunPaid, sl.who, delta, nil, t) end
            if ctx.mailbox and delta > 0 then G.VisitMoney(cat, delta, mail and mail.sale, mail and mail.mk) end
        end
    end
    money = m
    G.Balance(m, t)
end

-- the popup after collecting auction money: when the mailbox closes, or when the last AH sale mail with money is taken
local function ahMoneyLeft()
    for i = 1, num(pc(_G.GetInboxNumItems)) or 0 do
        local _, _, _, _, m = pc(_G.GetInboxHeaderInfo, i)
        if (num(m) or 0) > 0 and pc(_G.GetInboxInvoiceInfo, i) == "seller" then return true end
    end
    return false
end
function G.MaybePopup(v, closing)
    if not v or v.shown or not G.DB().opt.popup then return false end
    local ah = (v.src.auction or 0) > 0
    if not ah and not (closing and next(v.items or {})) then return false end -- F364: items only: when the mailbox closes
    if not closing and ahMoneyLeft() then return false end
    v.shown = true
    if ns.LedgerView and ns.LedgerView.Popup then pcall(ns.LedgerView.Popup, v) end
    return true
end
-- PriceHistory.ReadMail's new records: expired auctions count in the visit
function G.OnMailRecords(list)
    if not G.visit then return end
    for _, r in ipairs(list or {}) do if type(r) == "table" and r.k == "expired" then G.visit.expired = G.visit.expired + 1 end end
end

---------------------------------------------------------------- F169: paid runs (what a customer paid you to run them)
-- Names are the owner's private book: they never leave this machine and John's tool returns counts and totals only.
function G.RunName(who) return (tostring(who or ""):gsub("%-.*$", "")) end
function G.RunOK(r) return type(r) == "table" and num(r.t) ~= nil and num(r.a) ~= nil and type(r.who) == "string" end
function G.RunClear() G.DB().runs = {} end
function G.RunPaid(who, copper, note, t, c)
    copper = num(copper)
    if type(who) ~= "string" then return false end
    who = who:sub(1, 60) -- keep Name-Realm: it is the IsOwn and repeat-customer key; shorten only for display (G.RunName)
    if who == "" or not copper or copper <= 0 or G.IsOwn(who) then return false end
    local l = G.DB()
    t = t or now()
    l.runs[#l.runs + 1] = { t = t, c = c or G.Me(), who = who, a = floor(copper), note = type(note) == "string" and note:sub(1, 60) or nil }
    local cut, keep = t - G.KEEP_RUN_DAYS * DAY, {}
    for _, r in ipairs(l.runs) do if G.RunOK(r) and r.t >= cut then keep[#keep + 1] = r end end
    while #keep > G.RUNS_MAX do table.remove(keep, 1) end
    l.runs = keep
    return true
end
-- -> { n, sum, customers (distinct), repeats (customers paid more than once) } for one character, from <= t <= to
function G.RunTotals(from, to, char)
    local o, seen, n = { n = 0, sum = 0, customers = 0, repeats = 0 }, {}, nil
    for _, r in ipairs(G.DB().runs) do
        if G.RunOK(r) and r.t >= from and r.t <= to and inScope(r.c, char) then
            o.n = o.n + 1; o.sum = o.sum + r.a
            n = (seen[r.who] or 0) + 1; seen[r.who] = n
            if n == 1 then o.customers = o.customers + 1 elseif n == 2 then o.repeats = o.repeats + 1 end
        end
    end
    return o
end
-- F374: a post is noted at the call (the item and the deposit for it) and kept when the server confirms it; a cancel notes its fee
-- before the auction is gone and is kept on AUCTION_CANCELED. ponytail: posts confirm oldest first (one post per click, P2 unprobed).
G.pendPost, G.pendCancel = {}, {}
function G.NotePost(loc, dur, q, commodity)
    local C, CI = _G.C_AuctionHouse, _G.C_Item
    local id = num(pc(CI and CI.GetItemID, loc))
    if not id or not C then return end
    q = num(q) or 1
    local dep = commodity and pc(C.CalculateCommodityDeposit, id, dur, q) or (not commodity and pc(C.CalculateItemDeposit, loc, dur, q))
    G.pendPost[#G.pendPost + 1] = { id = id, q = q, dep = num(dep) }
end
local function keep(list, x) list[#list + 1] = x; while #list > G.LIST_MAX do table.remove(list, 1) end end
function G.Posted()
    local x = table.remove(G.pendPost, 1)
    if not x then return end
    x.t, x.c = now(), G.Me()
    keep(G.DB().posts, x)
    return x
end
function G.NoteCancel(aid)
    aid = num(aid)
    local C = _G.C_AuctionHouse
    if not aid or not C then return end
    ctx.cancel = now()
    local id
    for _, a in ipairs(pc(C.GetOwnedAuctions) or {}) do
        if type(a) == "table" and num(a.auctionID) == aid then id = type(a.itemKey) == "table" and num(a.itemKey.itemID) end
    end
    local P = ns.PriceHistory
    local seen = not id and P and P.DB().posted[aid]
    G.pendCancel[aid] = { id = id or (type(seen) == "table" and seen.id) or nil, fee = num(pc(C.GetCancelCost, aid)) or 0 }
end
function G.Cancelled(aid)
    aid = num(aid)
    local x = aid and G.pendCancel[aid]
    if not x then return end
    G.pendCancel[aid] = nil
    ctx.cancel = now()
    x.t, x.c = now(), G.Me()
    keep(G.DB().cancels, x)
    return x
end

local H = {}
H.PLAYER_ENTERING_WORLD = function() money = num(pc(_G.GetMoney)); G.session = G.session or now(); G.Balance(money, now()); G.RegisterTools() end
H.PLAYER_MONEY = function() G.OnMoney() end
H.MERCHANT_SHOW = function() ctx.merchant = true end
H.MERCHANT_CLOSED = function() ctx.merchant = false end
H.TRADE_SHOW = function()
    ctx.trade = true; ctx.settle = nil
    local n, r = pc(_G.UnitFullName, "NPC")
    if not n then n, r = pc(_G.UnitName, "NPC") end
    if type(n) == "string" and n ~= "" and not n:find("-", 1, true) and type(r) == "string" and r ~= "" then n = n .. "-" .. r end -- Name-Realm
    ctx.partner = n
end
-- F169: what the partner put in, kept as the settle the moment both sides have accepted (PLAYER_MONEY may land before TRADE_CLOSED)
H.TRADE_ACCEPT_UPDATE = function(p, tg)
    local ok = (p == 1 or p == true) and (tg == 1 or tg == true)
    local a = ok and num(pc(_G.GetTargetTradeMoney)) or nil
    local _, kind = pc(_G.IsInInstance)
    ctx.settle = (ctx.partner and a and a > 0 and kind == "party") and { who = ctx.partner, a = a, t = now() } or nil
end
H.TRADE_CLOSED = function()
    if ctx.settle then ctx.settle.t = now() end -- the window closed: two more seconds for the money to land
    ctx.partner = nil
    local T = _G.C_Timer; if T and T.After then pcall(T.After, 1, function() ctx.trade = false end) else ctx.trade = false end end
H.TAXIMAP_OPENED = function() ctx.taxi = true end
H.TAXIMAP_CLOSED = function() local T = _G.C_Timer; if T and T.After then pcall(T.After, 1, function() ctx.taxi = false end) else ctx.taxi = false end end
H.TRAINER_SHOW = function() ctx.trainer = true end
H.TRAINER_CLOSED = function() ctx.trainer = false end
H.AUCTION_HOUSE_SHOW = function() ctx.ah = true; G.pendPost, G.pendCancel = {}, {} end
H.AUCTION_HOUSE_CLOSED = function() ctx.ah = false; G.pendPost, G.pendCancel = {}, {} end
H.AUCTION_HOUSE_AUCTION_CREATED = function() ctx.post = now(); G.Posted() end
H.AUCTION_CANCELED = function(aid) G.Cancelled(aid) end
H.AUCTION_HOUSE_POST_ERROR = function() table.remove(G.pendPost, 1) end -- refused: it never goes up, so the next confirm is the next post
H.QUEST_TURNED_IN = function() ctx.quest = now() end
H.CHAT_MSG_MONEY = function() ctx.loot = now() end
H.CHAT_MSG_LOOT = function(msg) G.LootLine(msg) end
H.MAIL_SHOW = function() ctx.mailbox = true; ctx.mailQ = {}; G.takes = {}; G.sending = nil; G.VisitStart() end
H.MAIL_INBOX_UPDATE = function() if G.visit then G.InboxCount(); G.MaybePopup(G.visit, false) end end
H.MAIL_SUCCESS = function(id) G.SettleTake(true, id) end
H.MAIL_FAILED = function(id) if G.sending then G.SendDone(false) else G.SettleTake(false, id) end end
H.MAIL_SEND_SUCCESS = function() G.SendDone(true) end
H.MAIL_CLOSED = function()
    if not ctx.mailbox then return end -- the client sends MAIL_CLOSED twice
    ctx.mailbox = false
    G.takes = {}; G.sending = nil
    local v = G.VisitEnd()
    G.MaybePopup(v, true)
end
function G.OnEvent(e, a1, a2) local f = H[e]; if f then f(a1, a2) end end

---------------------------------------------------------------- John's tools (F300; Tools.lua loads after this file, so at login)
-- -> true the first time, false after (or without ns.Tools)
function G.RegisterTools()
    local TL = ns.Tools
    if G.toolsDone or not (TL and TL.Register) then return false end
    G.toolsDone = true
    local ranges = { "session", "today", "7d", "30d", "3m", "year", "all" }
    TL.Register("ledger.totals", { kind = "read", desc = "Gold in, out and net over a range, this character (copper)",
        args = { range = { type = "enum", values = ranges, req = true } }, returns = "{ in, out, net }",
        run = function(a)
            local from, to = G.Bounds(a.range, now(), G.session)
            local t = G.Totals(from, to, G.Me(), a.range == "session") -- this character only: alt gold never reaches the server (F357 rule 2)
            return { ["in"] = t.inSum, out = t.outSum, net = t.net }
        end })
    TL.Register("ledger.visits", { kind = "read", desc = "This character's newest mailbox visits: gold collected, items received, letters sent and left",
        args = { n = { type = "number", min = 1, max = 3 } }, returns = "{ { min = minutes ago, gold, items, sent, left } }",
        run = function(a)
            local rows, out, t = G.Visits(0, now(), G.Me()), {}, now() -- this character's visits only (alt mail never reaches the server)
            for i = 1, math.min(#rows, floor(a.n or 1)) do
                local v, q = rows[i], 0
                for _, n in pairs(v.items or {}) do q = q + n end
                out[i] = { min = floor((t - v.t) / 60), gold = v.total, items = q, sent = v.sent and v.sent.n or 0, left = v.left }
            end
            return out
        end })
    TL.Register("ledger.mailbox", { kind = "read", desc = "This character's mailbox gold by kind (AH sold, COD payments, from players) over a range, letters left at the last visit and letters with items or gold expiring within 3 days",
        args = { range = { type = "enum", values = ranges, req = true } }, returns = "{ visits, ah, cod, player, left, expiring }",
        run = function(a)
            local from, to = G.Bounds(a.range, now(), G.session)
            local s = G.MailSummary(from, to, G.Me(), now()) -- this character only (F357 rule 2)
            return { visits = s.visits, ah = s.ah, cod = s.cod, player = s.player, left = s.list[1] and s.list[1].left, expiring = s.expiring[1] and s.expiring[1].n or 0 }
        end })
    TL.Register("ledger.pace", { kind = "read", desc = "This character's gold per hour (session; mailbox money left out) or per day, burn, AH fees and the next gold goal's countdown",
        args = { range = { type = "enum", values = ranges, req = true } },
        returns = "{ net, perHour, perDay, burnHour, burnDay, fees, feePct, lost, goal, goalMin }",
        run = function(a)
            local from, to = G.Bounds(a.range, now(), G.session)
            local p = G.Pace(from, to, G.Me(), a.range == "session") -- this character only (F357 rule 2)
            local g = G.NextGoal(p)
            return { net = p.net, perHour = p.perHour, perDay = p.perDay, burnHour = p.burnHour, burnDay = p.burnDay, fees = p.fees,
                feePct = p.feePct and floor(p.feePct * 1000 + 0.5) / 10, lost = p.lost, goal = g and g.label, goalMin = g and g.eta and floor(g.eta / 60) }
        end })
    TL.Register("ledger.runs", { kind = "read", desc = "This character's paid runs over a range: how many, gold paid, distinct customers and repeat customers (never names)",
        args = { range = { type = "enum", values = ranges, req = true } }, returns = "{ n, sum, customers, repeats }",
        run = function(a)
            local from, to = G.Bounds(a.range, now(), G.session)
            return G.RunTotals(from, to, G.Me())
end })
    TL.Register("ledger.auctions", { kind = "read", desc = "This character's auctions over a range: posted, sold, expired, cancelled, sell-through %, deposits and cancel fees (copper), the 3 busiest items",
        args = { range = { type = "enum", values = ranges, req = true } },
        returns = "{ posted, sold, expired, cancelled, through, deposits, cancelFees, items = { { id, posted, sold, through } } }",
        run = function(a)
            local from, to = G.Bounds(a.range, now(), G.session)
            local rows, t = G.Accounting(from, to, G.Me()) -- this character only (F357 rule 2)
            local function pct(x) return x and floor(x * 100 + 0.5) end
            local items = {}
            for i = 1, min(3, #rows) do local r = rows[i]; items[i] = { id = r.id, posted = r.posted, sold = r.sold, through = pct(r.through) } end
            return { posted = t.posted, sold = t.sold, expired = t.expired, cancelled = t.cancelled, through = pct(t.through), deposits = t.dep,
                cancelFees = t.fees, items = items }
        end })
    TL.Register("ledger.open", { kind = "action", desc = "Open the Ledger on a tab",
        args = { tab = { type = "enum", values = { "recent", "byitem", "bought", "method", "visits", "gold", "auctions" }, req = true } },
        run = function(a)
            local U, V = ns.UI, ns.LedgerView
            if U and U.Open then U.Open("ledger") end
            if V and V.page then V.page:Tab(a.tab) end
            return true
        end })
    return true
end

-- hooks (after the call): repair, money taken from a mail, gold sent, a post, vendor sales from the bags
local function hook(tbl, name, fn)
    if type(tbl) == "table" and type(tbl[name]) == "function" and type(_G.hooksecurefunc) == "function" then
        pcall(_G.hooksecurefunc, tbl, name, function(...) pcall(fn, ...) end)
    end
end
function G.Hooks()
    hook(_G, "RepairAllItems", function() ctx.repair = now() end)
    hook(_G, "TakeInboxMoney", function(i) G.MailTake(i) end)
    hook(_G, "AutoLootMailItem", function(i) G.MailTake(i); G.LetterTake(i) end)
    hook(_G, "TakeInboxItem", function(i, slot) G.ItemTake(i, slot) end)
    hook(_G, "ReturnInboxItem", function() G.Returned() end)
    hook(_G, "SendMail", function(to) if G.IsOwn(to) then ctx.sendOwn = now() end; G.SendNote(to) end)
    hook(_G.C_AuctionHouse, "PostItem", function(loc, dur, q) ctx.post = now(); G.NotePost(loc, dur, q, false) end)
    hook(_G.C_AuctionHouse, "PostCommodity", function(loc, dur, q) ctx.post = now(); G.NotePost(loc, dur, q, true) end)
    hook(_G.C_AuctionHouse, "CancelAuction", function(aid) G.NoteCancel(aid) end)
    local function sold(bag, slot)
        if not ctx.merchant then return end
        local C = _G.C_Container
        local info = C and C.GetContainerItemInfo and pc(C.GetContainerItemInfo, bag, slot)
        local id, q = type(info) == "table" and num(info.itemID), type(info) == "table" and num(info.stackCount) or 1
        if not id then return end
        local price = num(select(11, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)))
        if price and price > 0 then G.VendorSale(id, q, price * q) end
    end
    hook(_G.C_Container, "UseContainerItem", sold)
    hook(_G, "UseContainerItem", sold)
end

if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1, a2) pcall(G.OnEvent, e, a1, a2) end)
        G.Hooks()
    end
end
