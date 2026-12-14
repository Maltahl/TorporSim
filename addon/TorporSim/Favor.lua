-- TorporSim: Market tab > "Favor & Writs" (owner 2026-12-09; OneForAll screenshots, patterns only). Three tabs in one page:
--   Overview:   Merchant's Favor recipes per profession (learned from the Azeroth Commerce Authority / Durotar Supply merchants when
--               their window opens), how to get Favor, the turn-in point with a map pin, the crates and what each gave you.
--   Calculator: the crate table (On AH, Favor, crate price, bundle cost, total, per Favor; Make when crafting the bundle is cheaper)
--               and a Favor goal: the cheapest mix of crates, your bags and bank first, Legacy Performance Bonus +15%.
--   Writs:      Craftsman's Writs for reputation. KEY RULE (owner): each writ turns in once per day, so a plan is days of DISTINCT
--               writs. Cheapest = least gold (more days), Quickest = fewest days (pricier writs too). Writs done today are left out.
-- Data: the guild pack G.favor (tools/build-favor-pack.mjs: client tables + QuestieDB). What no source has (a crate's bundle items,
-- Favor per sealed crate, the Favor recipe list) the addon records from the player's own turn-ins and merchant windows.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local F = {}
ns.Favor = F

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil
F.CURRENCY = 3402 -- Merchant's Favor (CurrencyTypes)
F.BONUS = 0.15 -- Legacy talent Performance Bonus: +15% Favor
F.FACTIONS = { Alliance = 2586, Horde = 2587 } -- Azeroth Commerce Authority / Durotar Supply and Logistics
F.GOALS = { { "Friendly", 3000 }, { "Honored", 9000 }, { "Revered", 21000 }, { "Exalted", 42000 } } -- classic absolute reputation
-- Dec 11-12 hotfix: the Craftsman's Writs are 175 rep / 1g, 225 rep / 2.5g (Lv20) and 300 rep / 6g (Lv35), one time each
F.WRIT_TIERS = { { "Journeyman", 175, 1 }, { "Expert", 225, 2.5 }, { "Artisan", 300, 6 } }
F.WRIT_LEVELS = { Expert = 20, Artisan = 35 }
function F.WritGold(tr)
    local g = tonumber(tr and tr[3]) or 0
    local M = ns.Market
    if M and M.CoinShort then
        local s = M.CoinShort(math.floor(g * 10000 + 0.5))
        return (s:gsub("|cff%x+", ""):gsub("|r", ""))
    end
    return string.format("%sg", tostring(math.floor(g * 10 + 0.5) / 10))
end

---------------------------------------------------------------- Favor (pure)
-- crates: {{id, favor (per crate), price (crate on the AH), bundle (cost to fill it), stock (in bags/bank), onAH?}}
-- goal: Favor to earn; o.bonus: Performance Bonus; o.stock: use crates in bags/bank first (only their bundle is paid then).
-- -> {favor, cost, lines = {{id, n, stock (of n from bags), cost}}, perFavor, short (true when the crates priced cannot reach it)}
function F.Plan(crates, goal, o)
    o = o or {}
    goal = max(0, num(goal) or 0)
    local mult = o.bonus and (1 + F.BONUS) or 1
    local opts = {}
    for _, c in ipairs(crates or {}) do
        local fv = num(c.favor)
        if fv and fv > 0 then
            local per = fv * mult
            if o.stock and (num(c.stock) or 0) > 0 and num(c.bundle) then opts[#opts + 1] = { c = c, each = c.bundle, per = per, cap = c.stock, stock = true } end
            if num(c.price) and num(c.bundle) then opts[#opts + 1] = { c = c, each = c.price + c.bundle, per = per, cap = num(c.onAH) } end
        end
    end
    table.sort(opts, function(a, b) local x, y = a.each / a.per, b.each / b.per; if x ~= y then return x < y end return (a.stock and 1 or 0) > (b.stock and 1 or 0) end)
    local got, cost, lines, by = 0, 0, {}, {}
    for _, op in ipairs(opts) do
        if got >= goal then break end
        local n = ceil((goal - got) / op.per)
        if op.cap then n = min(n, op.cap) end
        if n > 0 then
            local l = by[op.c.id]
            if not l then l = { id = op.c.id, n = 0, stock = 0, cost = 0 }; by[op.c.id] = l; lines[#lines + 1] = l end
            l.n, l.cost = l.n + n, l.cost + n * op.each
            if op.stock then l.stock = l.stock + n end
            got, cost = got + n * op.per, cost + n * op.each
        end
    end
    return { favor = got, cost = cost, lines = lines, perFavor = got > 0 and cost / got or nil, short = got < goal }
end
-- a crate takes any ONE of its bundles ({{id, n}}: n of one item). The cheapest bundle: each item at the cheaper of the AH and
-- crafting it, what you have (have(id), bags + bank) free. -> cost, bundle {id, n}, make (crafting it was cheaper), or nil
function F.BestBundle(bundles, ah, craft, have)
    local best, pick, make
    for _, b in ipairs(bundles or {}) do
        local a, c = ah and num(ah(b.id)), craft and num(craft(b.id))
        local each = (a and c) and min(a, c) or a or c
        local need = max(0, (num(b.n) or 1) - (have and num(have(b.id)) or 0))
        local cost = need == 0 and 0 or each and each * need
        if cost and (not best or cost < best) then best, pick, make = cost, b, (c and (not a or c < a)) and true or false end
    end
    return best, pick, make or false
end

---------------------------------------------------------------- Writs (pure)
-- writs: {{id, rep, cost}} (cost nil = not priced: left out); goal: reputation still to go; done[id] = turned in today.
-- slots: day 1 has every writ not done today, later days every writ; at most one of each writ per day. The plan takes the cheapest
-- reputation first among the slots of `days` days. ponytail: greedy by cost per reputation, may overshoot by part of one writ.
function F.Slots(writs, goal, days, done)
    local slots = {}
    for _, w in ipairs(writs or {}) do
        if num(w.cost) and num(w.rep) and w.rep > 0 then
            for d = 1, days do if not (d == 1 and done and done[w.id]) then slots[#slots + 1] = { w = w, day = d } end end
        end
    end
    table.sort(slots, function(a, b)
        local x, y = a.w.cost / a.w.rep, b.w.cost / b.w.rep
        if x ~= y then return x < y end
        if a.day ~= b.day then return a.day < b.day end
        return a.w.id < b.w.id
    end)
    local got, cost, take, perDay, count = 0, 0, {}, {}, {}
    for _, s in ipairs(slots) do
        if got >= goal then break end
        got, cost = got + s.w.rep, cost + s.w.cost
        take[#take + 1] = s
        local p = perDay[s.day] or { n = 0, cost = 0, rep = 0 }; perDay[s.day] = p
        p.n, p.cost, p.rep = p.n + 1, p.cost + s.w.cost, p.rep + s.w.rep
        count[s.w.id] = (count[s.w.id] or 0) + 1
    end
    local last = 0
    for d in pairs(perDay) do last = max(last, d) end
    return { rep = got, cost = cost, n = #take, days = last, perDay = perDay, count = count, short = got < goal, take = take }
end
-- three plans (owner 2026-12-09): Quickest = the fewest days that can reach the goal, then the cheapest writs within them;
-- Within = the cheapest set that reaches it within `within` days (default 7; nil when even the quickest needs more days);
-- Cheapest = the least gold whatever the days (one of the best writ a day). Each writ at most once a day, done today left out.
function F.WritPlans(writs, goal, done, within)
    goal = max(0, num(goal) or 0)
    within = max(1, floor(num(within) or 7))
    local priced, best, cap1, capN = {}, nil, 0, 0
    for _, w in ipairs(writs or {}) do
        if num(w.cost) and num(w.rep) and w.rep > 0 then
            priced[#priced + 1] = w
            capN = capN + w.rep
            if not (done and done[w.id]) then cap1 = cap1 + w.rep end
            if not best or w.cost / w.rep < best.cost / best.rep then best = w end
        end
    end
    if goal <= 0 or #priced == 0 then return nil end
    local days = 1
    if cap1 < goal then days = 1 + ceil((goal - cap1) / max(1, capN)) end
    local quick = F.Slots(priced, goal, days, done)
    local cdays = ceil(goal / best.rep) + ((done and done[best.id]) and 1 or 0)
    local cheap = F.Slots(priced, goal, max(cdays, days), done)
    local inN = within >= days and F.Slots(priced, goal, within, done) or nil
    return { quickest = quick, within = inN, withinDays = within, cheapest = cheap }
end
-- sort table rows by key (nil values last; text keys a-z); desc flips
function F.SortRows(rows, key, desc)
    table.sort(rows, function(a, b)
        local x, y = a[key], b[key]
        if x == nil or y == nil then if (x == nil) ~= (y == nil) then return x ~= nil end return (a.id or 0) < (b.id or 0) end
        if x == y then return (a.id or 0) < (b.id or 0) end
        if type(x) ~= type(y) then x, y = tostring(x), tostring(y) end
        if desc then return x > y end
        return x < y
    end)
    return rows
end
-- "4h 27m" until the daily reset
function F.Dur(s)
    s = max(0, floor(num(s) or 0))
    local h, m = floor(s / 3600), floor(s % 3600 / 60)
    if h > 0 then return string.format("%dh %dm", h, m) end
    return string.format("%dm", m)
end
-- writs turned in since the last daily reset: store = {reset (time of the next reset when written), ids = {[writ] = true}}
function F.DoneToday(store, now, resetIn)
    if type(store) ~= "table" then return {} end
    local nextReset = floor((num(now) or 0) + (num(resetIn) or 0))
    if not store.reset or math.abs(store.reset - nextReset) > 120 then store.reset, store.ids = nextReset, {} end -- a new day
    store.ids = type(store.ids) == "table" and store.ids or {}
    return store.ids
end
function F.GoalRep(goalName, value)
    for _, g in ipairs(F.GOALS) do if g[1] == goalName then return max(0, g[2] - (num(value) or 0)) end end
    return 0
end

---------------------------------------------------------------- plan after the price list (F150, spec naowh-writs-orders; pure)
F.CRATE_CAP = 40 -- crates may repeat, at most this many per amount plan
F.STEP = 1.2 -- a listing priced above this times the cheapest buyable one is skipped
F.RANKS = { { "Exalted", 42000 }, { "Revered", 21000 }, { "Honored", 9000 }, { "Friendly", 3000 } } -- classic ladder (game facts)
-- writs: {{id, rep, cost, zone?, npc?}}; o = {carried = {[id]}, done = {[id]}, skip = {[id]}, fastest = bool}.
-- Carried writs go in first (even at goal 0), then the least gold per rep until the goal is met. A writ done today and a left-out
-- one are not planned (a carried one is, you hand it in anyway); an unpriced one is counted, not planned.
-- fastest: a writ in a zone already on the route counts first when its price per rep is at most 1.5x the overall best.
-- -> {orders = {{id, rep, cost, zone}}, rep, cost, unpriced, short}
function F.PlanOrders(writs, goal, o)
    o = o or {}
    goal = max(0, num(goal) or 0)
    local orders, got, cost, unpriced, zones, taken = {}, 0, 0, 0, {}, {}
    local function take(w)
        orders[#orders + 1] = { id = w.id, rep = w.rep, cost = num(w.cost) or 0, zone = w.zone, npc = w.npc, q = w.q, ask = w.ask }
        taken[w.id] = true
        got, cost = got + (num(w.rep) or 0), cost + (num(w.cost) or 0)
        if w.zone then zones[w.zone] = true end
    end
    for _, w in ipairs(writs or {}) do
        if o.carried and o.carried[w.id] then
            take(w)
            if not (num(w.cost) and num(w.rep) and w.rep > 0) then unpriced = unpriced + 1 end -- carried, but cannot be priced
        end
    end
    local pool, best = {}, nil
    for _, w in ipairs(writs or {}) do
        if not taken[w.id] and not (o.done and o.done[w.id]) and not (o.skip and o.skip[w.id]) then
            if num(w.cost) and num(w.rep) and w.rep > 0 then
                w.per_ = w.cost / w.rep
                pool[#pool + 1] = w
                if not best or w.per_ < best then best = w.per_ end
            else unpriced = unpriced + 1 end
        end
    end
    table.sort(pool, function(a, b) if a.per_ ~= b.per_ then return a.per_ < b.per_ end return a.id < b.id end)
    while got < goal and #pool > 0 do
        local pick = 1
        if o.fastest then
            for i, w in ipairs(pool) do if w.zone and zones[w.zone] and w.per_ <= best * 1.5 then pick = i; break end end
        end
        take(table.remove(pool, pick))
    end
    for _, w in ipairs(writs or {}) do w.per_ = nil end
    return { orders = orders, rep = got, cost = cost, unpriced = unpriced, short = got < goal }
end
-- crates: {{id, favor, cost}}: the cheapest per Favor, repeated, at most F.CRATE_CAP crates
function F.PlanCrates(crates, goal)
    goal = max(0, num(goal) or 0)
    local best
    for _, c in ipairs(crates or {}) do
        if num(c.favor) and c.favor > 0 and num(c.cost) and (not best or c.cost / c.favor < best.cost / best.favor) then best = c end
    end
    local orders, got, cost = {}, 0, 0
    while best and got < goal and #orders < F.CRATE_CAP do
        orders[#orders + 1] = { id = best.id, favor = best.favor, cost = best.cost }
        got, cost = got + best.favor, cost + best.cost
    end
    return { orders = orders, favor = got, cost = cost, short = got < goal }
end
-- left to buy = planned - the most held since planning (a crate filled later does not put its goods back). held in bags/bank, mail =
-- an AH buy still in the mailbox (counts as held). st = {max} of this item, kept in the plan.
function F.LeftToBuy(planned, held, mail, st)
    st.max = max(st.max or 0, (num(held) or 0) + (num(mail) or 0))
    return max(0, (num(planned) or 0) - st.max)
end
function F.PriceTone(price, planned)
    if not (num(price) and num(planned)) then return nil end
    if price <= planned then return "ok" end
    return price <= planned * 1.1 and "near" or "over"
end
-- the plan buyer, one item at a time: an unanswered search is retried (3 silent in all), then "unchecked" (never read as none listed)
function F.ShopCheck(s, answered, n)
    if not s then return { tries = 0, status = "checking" } end
    if answered then s.status = (num(n) or 0) > 0 and "listed" or "none"; s.n = n
    else
        s.tries = s.tries + 1
        if s.tries >= 3 then s.status = "unchecked" end
    end
    return s
end
-- listings {{price, qty}}, need n: commodities bought in rising price order, an auction takes the lowest one that does not exceed
-- what is still needed (one per click). Any listing above F.STEP x the cheapest buyable one is skipped.
-- -> {buy = {{price, n}}, n, cost, note}
function F.ShopPick(listings, need, kind)
    local l = {}
    for _, x in ipairs(listings or {}) do if num(x.price) and (num(x.qty) or 0) > 0 then l[#l + 1] = x end end
    table.sort(l, function(a, b) return a.price < b.price end)
    local r, left = { buy = {}, n = 0, cost = 0 }, num(need) or 0
    if kind == "auction" then
        for _, x in ipairs(l) do
            if x.qty <= left then r.buy[1] = { price = x.price, n = x.qty }; r.n, r.cost = x.qty, x.price * x.qty; break end
        end
        if #r.buy == 0 and #l > 0 then r.note = "bigger stacks" end
        return r
    end
    local floor_ = l[1] and l[1].price
    for _, x in ipairs(l) do
        if left <= 0 or x.price > floor_ * F.STEP then break end
        local n = min(x.qty, left)
        r.buy[#r.buy + 1] = { price = x.price, n = n }
        r.n, r.cost, left = r.n + n, r.cost + n * x.price, left - n
    end
    return r
end
-- the second, delayed click: needed when the price is over our scan price by more than 50%, over the first price seen this visit by
-- more than the step, or the quote is dearer than the listing. c = {price, scan?, first?, step?, quote?, listing?}
function F.NeedsArm(c)
    if num(c.scan) and c.price > c.scan * 1.5 then return true end
    if num(c.first) and c.price > c.first + (num(c.step) or 0) then return true end
    if num(c.quote) and num(c.listing) and c.quote > c.listing then return true end
    return false
end
-- one click: -> "buy" | "armed" (first click) | "wait" (second click before 1 s)
function F.ArmClick(st, t, needs)
    if not needs then st.armedAt = nil; return "buy" end
    if not st.armedAt then st.armedAt = t; return "armed" end
    if t - st.armedAt < 1 then return "wait" end
    st.armedAt = nil
    return "buy"
end
-- orders {{id (the writ item), buy = {[item] = n}}}, status[item] = "listed" | "none" | "checking" | "unchecked": the writ is bought only
-- when all its goods are listed, its goods only while the writ is listed (either alone hands nothing in). -> {{item, n}}
function F.BuyList(orders, status)
    local out, goods = {}, {}
    for _, o in ipairs(orders or {}) do
        local ok = status[o.id] == "listed"
        for it in pairs(o.buy or {}) do if status[it] ~= "listed" then ok = false end end
        if ok then
            out[#out + 1] = { item = o.id, n = 1 }
            for it, n in pairs(o.buy or {}) do goods[it] = (goods[it] or 0) + n end
        end
    end
    local g = {}
    for it, n in pairs(goods) do g[#g + 1] = { item = it, n = n } end
    table.sort(g, function(a, b) return a.item < b.item end)
    table.sort(out, function(a, b) return a.item < b.item end)
    for _, x in ipairs(g) do out[#out + 1] = x end
    return out
end
-- hand-in route. stops {{id, x, y, c (continent)}}, from {x, y, c}: nearest first, then 2-opt; another continent is a large fixed distance
local FAR = 1e6
local function dist(a, b) if not (a and b) then return 0 end if a.c ~= b.c then return FAR end return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local function plen(p, from) local d, prev = 0, from; for _, s in ipairs(p) do d = d + dist(prev, s); prev = s end return d end
function F.Route(stops, from)
    local left, path, cur = {}, {}, from
    for i, s in ipairs(stops or {}) do left[i] = s end
    while #left > 0 do
        local bi, bd = 1, math.huge
        for i, s in ipairs(left) do local d = dist(cur, s); if d < bd then bi, bd = i, d end end
        cur = table.remove(left, bi); path[#path + 1] = cur
    end
    local n, improved, pass_ = #path, true, 0
    while improved and pass_ < 50 do
        improved, pass_ = false, pass_ + 1
        local base = plen(path, from)
        for i = 1, n - 1 do
            for j = i + 1, n do
                local t = {}
                for k = 1, n do t[k] = path[k] end
                local a, b = i, j
                while a < b do t[a], t[b] = t[b], t[a]; a, b = a + 1, b - 1 end
                local d = plen(t, from)
                if d < base - 1e-9 then path, base, improved = t, d, true end
            end
        end
    end
    return path
end
-- a hand-in takes its stop off the route, re-routed from where you stand, only while this route is the active one
function F.RerouteAfter(route, active, handedId, from)
    if active ~= route.id then return route end
    local rest = {}
    for _, s in ipairs(route.stops) do if s.id ~= handedId then rest[#rest + 1] = s end end
    return { id = route.id, stops = F.Route(rest, from) }
end
-- unlearned flight points within 500 yd of a stop (none until any flight point is known)
function F.NearFlights(stop, nodes, anyKnown)
    local out = {}
    if not anyKnown then return out end
    for _, nd in ipairs(nodes or {}) do if not nd.known and nd.c == stop.c and dist(stop, nd) <= 500 then out[#out + 1] = nd end end
    return out
end
-- Coin Pouch: the first gold gain within 5 s of opening one is its pay
function F.PouchOpen(st, item, t) st.item, st.at, st.paid = item, t, nil end
function F.PouchMoney(st, t, delta)
    if not st.item or st.paid or t - st.at > 5 or not num(delta) or delta <= 0 then return nil end
    st.paid = true
    return delta
end
function F.PouchAvg(avg, item, pay)
    local a = avg[item] or { n = 0, sum = 0 }
    avg[item] = a
    a.n, a.sum = a.n + 1, a.sum + pay
    return a.sum / a.n
end
-- the standing after adding rep (absolute reputation, the classic ladder)
function F.RankAfter(value, add)
    local v = (num(value) or 0) + (num(add) or 0)
    for _, r in ipairs(F.RANKS) do if v >= r[2] then return r[1] end end
    return "Neutral"
end
-- carried-writs strip: writs {{id, ask, askN, rep}}, carried set, have[ask] = {bags, bank, mail} -> rows {id, ask, where = bags | bank | mail | missing},
-- the rep they add and the rank that brings
function F.Strip(writs, carried, have, value)
    local rows, rep = {}, 0
    for _, w in ipairs(writs or {}) do
        if carried and carried[w.id] then
            local h, where = have and have[w.ask] or {}, "missing"
            for _, k in ipairs({ "bags", "bank", "mail" }) do if (num(h[k]) or 0) > 0 then where = k; break end end
            rows[#rows + 1] = { id = w.id, ask = w.ask, askN = w.askN, where = where }
            rep = rep + (num(w.rep) or 0)
        end
    end
    return { rows = rows, rep = rep, rank = F.RankAfter(value, rep) }
end
-- auto hand-in (opt-in): only quests on our writ/crate list, never in combat, never with a reward choice
function F.HandInOK(q, listed, hasChoice, inCombat)
    return listed and listed[q] ~= nil and not hasChoice and not inCombat or false
end
-- the secure Open-next button: attribute changes wait out combat
function F.Defer(queue, inCombat, fn)
    if inCombat then queue[#queue + 1] = fn else fn() end
end
function F.Flush(queue)
    local q = {}
    for i, f in ipairs(queue) do q[i] = f; queue[i] = nil end
    for _, f in ipairs(q) do pcall(f) end
end

---------------------------------------------------------------- client
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end local d = _G.TorporSimDB; d.favor = type(d.favor) == "table" and d.favor or {}; return d.favor end
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end local c = _G.TorporSimCharDB; c.favor = type(c.favor) == "table" and c.favor or {}; return c.favor end
local function now() return num(pc(_G.time)) or os.time() end
function F.Data() local GD = ns.GD; local d = GD and GD.Data and pc(GD.Data); return type(d) == "table" and d.favor or nil end
function F.Have()
    local C = _G.C_CurrencyInfo
    local t = C and C.GetCurrencyInfo and pc(C.GetCurrencyInfo, F.CURRENCY)
    return type(t) == "table" and num(t.quantity) or nil
end
function F.ResetIn()
    local D = _G.C_DateAndTime
    return num(D and D.GetSecondsUntilDailyReset and pc(D.GetSecondsUntilDailyReset)) or num(pc(_G.GetQuestResetTime))
end
-- done today: our QUEST_TURNED_IN record, plus the quest log's own daily flag (it clears at the reset)
function F.Done()
    local c = cdb(); c.writs = type(c.writs) == "table" and c.writs or {}
    local done = F.DoneToday(c.writs, now(), F.ResetIn() or 0)
    local Q = _G.C_QuestLog
    local d = F.Data()
    if Q and Q.IsQuestFlaggedCompleted then for _, w in ipairs(d and d.writs or {}) do if w.q and pc(Q.IsQuestFlaggedCompleted, w.q) then done[w.id] = true end end end
    return done
end
-- writ rows filtered by a search (asked item's name) and grouped: "none" | "tier" -> rows with {head = tier} between groups
F.GROUPS = { "none", "tier" }
function F.Filter(ws, text, group)
    text = tostring(text or ""):lower()
    local out = {}
    for _, w in ipairs(ws or {}) do if text == "" or tostring(w.askN or ""):lower():find(text, 1, true) then out[#out + 1] = w end end
    if group ~= "tier" then return out end
    local g = {}
    for _, tr in ipairs(F.WRIT_TIERS) do
        local first = true
        for _, w in ipairs(out) do if w.tier == tr[1] then if first then g[#g + 1] = { head = tr[1] }; first = false end g[#g + 1] = w end end
    end
    return g
end
function F.Rep()
    local A = ns.AH
    local side = (A and A.Mine and pc(A.Mine)) or "Alliance"
    local CP = ns.Compat
    local name, _, standing, _, _, value = nil, nil, nil, nil, nil, nil
    if CP and CP.FactionInfoByID then name, _, standing, _, _, value = CP.FactionInfoByID(F.FACTIONS[side] or F.FACTIONS.Alliance) end
    return num(value) or 0, name or (side == "Horde" and "Durotar Supply and Logistics" or "Azeroth Commerce Authority"), standing
end
local function count(id) return num(pc(ns.Compat and ns.Compat.ItemCount or _G.GetItemCount, id, true)) or 0 end
-- the merchant window: recipes priced in Merchant's Favor -> TorporSimDB.favor.recipes[item] = {f = favor, n = name}
function F.ReadMerchant()
    local n = num(pc(_G.GetMerchantNumItems)) or 0
    local seen = 0
    for i = 1, min(n, 300) do
        local link = pc(_G.GetMerchantItemLink, i)
        local id = num(tostring(link or ""):match("item:(%d+)"))
        for j = 1, num(pc(_G.GetMerchantItemCostInfo, i)) or 0 do
            local _, value, clink, cname = pc(_G.GetMerchantItemCostItem, i, j)
            local cur = num(tostring(clink or ""):match("currency:(%d+)"))
            if id and (cur == F.CURRENCY or cname == "Merchant's Favor") and num(value) then
                adb().recipes = adb().recipes or {}
                adb().recipes[id] = { f = num(value), n = tostring(link):match("%[(.-)%]") }
                seen = seen + 1
            end
        end
    end
    return seen
end
-- a sealed crate turned in: the Favor it gave, per tier (the next CURRENCY_DISPLAY_UPDATE of Merchant's Favor)
local pendingTier
function F.OnTurnIn(questID)
    local d = F.Data()
    for _, s in ipairs(d and d.sealed or {}) do if s.q == questID then pendingTier = { tier = s.tier, at = now() } end end
    for _, w in ipairs(d and d.writs or {}) do if w.q == questID then F.Done()[w.id] = true end end
    F.PlanTurnIn(questID, now())
end
function F.OnCurrency(cur, change)
    if num(cur) ~= F.CURRENCY or not pendingTier or now() - pendingTier.at > 10 or not num(change) or change <= 0 then return end
    adb().seen = adb().seen or {}
    adb().seen[pendingTier.tier] = num(change)
    pendingTier = nil
end

-- the plan of this character (spec section 3): TorporSimCharDB.favor.plan = {kind, made, orders = {{id, q, cost, done}}, bought, spent};
-- a new plan ends the old one and logs it in favor.runs (the last 20)
local function logRun(c, t)
    local p = c.plan
    if not p then return end
    local n = 0
    for _, o in ipairs(p.orders or {}) do if o.done then n = n + 1 end end
    c.runs = type(c.runs) == "table" and c.runs or {}
    c.runs[#c.runs + 1] = { at = t, kind = p.kind, orders = n, spent = p.spent or 0, pouches = p.pouches or 0 }
    while #c.runs > 20 do table.remove(c.runs, 1) end
end
function F.StartPlan(kind, orders, t)
    local c = cdb()
    logRun(c, t)
    local o = {}
    for i, x in ipairs(orders or {}) do o[i] = { id = x.id, q = x.q, cost = x.cost, npc = x.npc, ask = x.ask, rep = x.rep } end
    c.plan = { kind = kind, made = t, orders = o, bought = {}, spent = 0 }
    return c.plan
end
function F.PlanTurnIn(q, t)
    local p = cdb().plan
    if not p then return end
    for _, o in ipairs(p.orders or {}) do
        if o.q == q and not o.done then o.done = true; p.spent = (p.spent or 0) + (num(o.cost) or 0); return o end
    end
end
-- a plan for a reputation goal from the priced writs, what is carried (the writ item in the bags), done today and left out
function F.PlanNow(rep, fastest, rows)
    local ws, carried = {}, {}
    for _, w in ipairs(rows or F.WritRows()) do
        ws[#ws + 1] = { id = w.id, q = w.q, ask = w.ask, rep = w.rep, cost = w.cost, npc = w.npc, zone = w.npc and w.npc.zone }
        if count(w.id) > 0 then carried[w.id] = true end
    end
    return F.PlanOrders(ws, rep, { carried = carried, done = F.Done(), skip = cdb().skip, fastest = fastest })
end
-- goods still to buy for the saved plan: {items, units}
function F.LeftNow(persist)
    local p = cdb().plan
    local items, units = 0, 0
    if not p then return { items = 0, units = 0 } end
    local bought = type(p.bought) == "table" and p.bought or {}
    local want = {}
    for _, o in ipairs(p.orders or {}) do
        if not o.done then
            want[o.id] = (want[o.id] or 0) + 1
            if o.ask then want[o.ask] = (want[o.ask] or 0) + 1 end
        end
    end
    for it, n in pairs(want) do
        local st = type(bought[it]) == "table" and bought[it] or {}
        if persist then bought[it] = st; p.bought = bought else st = { max = st.max } end -- a read (John) never writes the plan
        local left = F.LeftToBuy(n, count(it), 0, st)
        if left > 0 then items, units = items + 1, units + left end
    end
    return { items = items, units = units }
end
-- where the player stands: {x, y, c = zone name} in the same zone-local units as the customers, or nil when unknown
function F.Here()
    local z = pc(_G.GetRealZoneText) or pc(_G.GetZoneText)
    local M = _G.C_Map
    local map = M and M.GetBestMapForUnit and pc(M.GetBestMapForUnit, "player")
    local pos = map and M.GetPlayerMapPosition and pc(M.GetPlayerMapPosition, map, "player")
    local x, y = pos and pos.GetXY and pc(pos.GetXY, pos)
    if z and z ~= "" and num(x) and num(y) then return { x = x * 100, y = y * 100, c = z } end
end
function F.PlanRoute()
    local p = cdb().plan
    local stops, first = {}, nil
    for _, o in ipairs(p and p.orders or {}) do
        local n = o.npc
        if not o.done and n and n.x and n.y then
            first = first or n
            stops[#stops + 1] = { id = o.id, x = n.x, y = n.y, c = n.zone or 0, n = n.n, zone = n.zone } -- coordinates are zone-local: another zone is another c
        end
    end
    if not first then return {} end
    return F.Route(stops, F.Here())
end

-- models for the pages
local function env()
    local CB = ns.Crafts
    if not (CB and CB.Env) then return nil end
    return CB.Env(CB.Data and CB.Data(), CB.MyRanks and CB.MyRanks() or {}, (ns.AH and ns.AH.Mine and pc(ns.AH.Mine)))
end
function F.CrateRows()
    local d, e = F.Data(), env()
    local seen = adb().seen or {}
    local S_ = F.useStock
    local out = {}
    for _, c in ipairs(d and d.crates or {}) do
        local st = ns.AH and ns.AH.Latest and pc(ns.AH.Latest)
        local it = type(st) == "table" and type(st.items) == "table" and st.items[c.id]
        local bundle, pick, make = F.BestBundle(c.bundles, e and e.auction, e and e.crafted, S_ and count or nil)
        out[#out + 1] = { id = c.id, n = c.n, tier = c.tier, kind = c.kind, favor = num(c.favor) or seen[c.tier], price = e and e.auction(c.id), onAH = it and num(it.qty) or nil,
            bundle = bundle, pick = pick, make = make, stock = count(c.id) }
    end
    for _, r in ipairs(out) do
        r.total = (r.price and r.bundle) and r.price + r.bundle or nil
        r.per = (r.total and r.favor) and r.total / r.favor or nil
    end
    table.sort(out, function(a, b) if (a.per == nil) ~= (b.per == nil) then return a.per ~= nil end if a.per and a.per ~= b.per then return a.per < b.per end return a.n < b.n end)
    return out
end
function F.WritRows()
    local d, e = F.Data(), env()
    local out = {}
    for _, w in ipairs(d and d.writs or {}) do
        local wp, ip = e and e.auction(w.id), e and e.auction(w.ask)
        if e and e.crafted then local c = e.crafted(w.ask); if c and (not ip or c < ip) then ip = c end end
        local cost = (wp and ip) and wp + ip or nil
        local st = ns.AH and ns.AH.Latest and pc(ns.AH.Latest)
        local it = type(st) == "table" and type(st.items) == "table" and st.items[w.id]
        out[#out + 1] = { id = w.id, q = w.q, ask = w.ask, askN = w.askN, rep = w.rep, tier = w.tier, wp = wp, ip = ip, cost = cost, per = cost and cost / w.rep or nil, onAH = it and num(it.qty) or nil, npc = w.npc }
    end
    table.sort(out, function(a, b) if (a.per == nil) ~= (b.per == nil) then return a.per ~= nil end if a.per and a.per ~= b.per then return a.per < b.per end return a.id < b.id end)
    return out
end
-- "Copy for TSM": a TSM group import string of item ids ("i:123,i:456")
function F.TSMString(ids) local t = {}; for _, id in ipairs(ids or {}) do t[#t + 1] = "i:" .. id end return table.concat(t, ",") end

---------------------------------------------------------------- the page
local function coin(c) local M = ns.Market; return c and M and M.Coin and M.Coin(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
local function short(c) local M = ns.Market; return c and M and M.CoinShort and M.CoinShort(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
local function pin(list)
    local W = ns.Way
    if not (W and W.Set) then return false end
    local out = {}
    for _, l in ipairs(list) do
        local map = l.map or (W.MapByName and W.MapByName(l.zone))
        if map and l.x and l.y then out[#out + 1] = { map = map, x = l.x, y = l.y, text = l.text or l.n or "" } end
    end
    if #out == 0 then return false end
    W.Set(out)
    return true
end
F.Pin = pin
local function searchAH(id) local M = ns.Market; if id and M and M.SearchAH then return M.SearchAH(id) end end

local PROF_ICON = { Alchemy = "Trade_Alchemy", Blacksmithing = "Trade_BlackSmithing", Cooking = "INV_Misc_Food_15", Enchanting = "Trade_Engraving",
    Engineering = "Trade_Engineering", ["First Aid"] = "Spell_Holy_SealOfSacrifice", Leatherworking = "Trade_LeatherWorking", Tailoring = "Trade_Tailoring" }
local TIER_C = { Apprentice = "FFFFFF", Journeyman = "4CC26A", Expert = "66B3FF", Artisan = "C080FF", Elite = "FF9F1C" }
local CRATE_ICON = "Interface\\Icons\\INV_Crate_01"
-- favor recipe cards: {{prof, n}} sorted by name (pure)
function F.Cards(recipes)
    local by, out = {}, {}
    for _, r in ipairs(recipes or {}) do by[r.prof] = (by[r.prof] or 0) + 1 end
    for p, n in pairs(by) do out[#out + 1] = { prof = p, n = n } end
    table.sort(out, function(a, b) return a.prof < b.prof end)
    return out
end

local RIGHT_W, ROW_H, PAD = 270, 24, 8
function F.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local c0 = cdb()
    local S = { find = "", group = c0.group or "none", tab = c0.tab or "overview", goal = c0.goal or 125, bonus = c0.bonus and true or false,
        stock = c0.stock ~= false, rgoal = c0.rgoal or "Honored", within = c0.within or 7, rows = {}, prof = nil, sort = {}, desc = {} }
    f.S = S
    local function save(k, v) S[k] = v; cdb()[k] = v; f:Refresh() end
    -- a small dropdown: a button that opens a list of options under it
    local function dropdown(w, options, get, set, label)
        local b = Th.Button(f, "", w, nil, false, 20)
        local m = Th.Panel(f, Th.C.bg, Th.C.border); m:SetSize(w, #options * 20 + 4); m:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2); m:Hide()
        pcall(m.SetFrameStrata, m, "DIALOG")
        for i, o in ipairs(options) do
            local ob = Th.Button(m, L[o[2]], w - 4, function() m:Hide(); set(o[1]) end, false, 20); ob:SetPoint("TOPLEFT", 2, -2 - (i - 1) * 20)
        end
        b:SetScript("OnClick", function() m:SetShown(not m:IsShown()) end)
        function b.Paint() local v = get(); for _, o in ipairs(options) do if o[1] == v then b:SetText(L[label] .. ": " .. L[o[2]] .. "  v") end end end
        b.menu = m
        return b
    end
    local function box(w, numeric, onEnter)
        local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
        if not ok or not eb then return nil end
        eb:SetSize(w, 20); eb:SetAutoFocus(false); if numeric then eb:SetNumeric(true) end
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); onEnter(self:GetText() or "") end)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        return eb
    end
    -- row 1: the three tabs; row 2: the tab's own controls
    local tabs = {}
    for i, t in ipairs({ { "overview", "Overview" }, { "calc", "Calculator" }, { "writs", "Craftsman's Writs" } }) do
        local b = Th.Button(f, L[t[2]], 140, function() save("tab", t[1]) end, false, 22); b:SetPoint("TOPLEFT", PAD + (i - 1) * 144, -PAD)
        tabs[t[1]] = b
    end
    local Y2 = -PAD - 30
    local ctl = { calc = {}, writs = {} }
    -- writs: search, goal, group by, finish within N days
    local findBox = box(160, false, function(t) S.find = t; f:Refresh() end)
    if findBox then
        findBox:SetPoint("TOPLEFT", PAD + 6, Y2); findBox:SetScript("OnTextChanged", function(self) S.find = self:GetText() or ""; f:Refresh() end)
        ctl.writs[#ctl.writs + 1] = findBox
    end
    local goalOpts = {}
    for _, g in ipairs(F.GOALS) do goalOpts[#goalOpts + 1] = { g[1], g[1] } end
    local goalDD = dropdown(140, goalOpts, function() return S.rgoal end, function(v) save("rgoal", v) end, "Goal"); goalDD:SetPoint("TOPLEFT", PAD + 176, Y2)
    local groupDD = dropdown(140, { { "none", "None" }, { "tier", "Tier" } }, function() return S.group end, function(v) save("group", v) end, "Group by")
    groupDD:SetPoint("LEFT", goalDD, "RIGHT", 6, 0)
    local wl = Th.Text(f, L["Finish within"], Th.C.muted); wl:SetPoint("LEFT", groupDD, "RIGHT", 12, 0)
    local withinBox = box(36, true, function(t) save("within", max(1, num(t) or 7)) end)
    if withinBox then withinBox:SetPoint("LEFT", wl, "RIGHT", 8, 0) end
    local wd = Th.Text(f, L["days"], Th.C.muted); wd:SetPoint("LEFT", withinBox or wl, "RIGHT", 6, 0)
    for _, x in ipairs({ goalDD, groupDD, wl, withinBox, wd }) do ctl.writs[#ctl.writs + 1] = x end
    -- calculator: Favor to earn, Calculate, the two toggles
    local gl = Th.Text(f, L["Favor to earn"], Th.C.muted); gl:SetPoint("TOPLEFT", PAD + 6, Y2 - 4)
    local goalBox = box(60, true, function(t) save("goal", num(t) or S.goal) end)
    if goalBox then goalBox:SetPoint("LEFT", gl, "RIGHT", 10, 0) end
    local calcB = Th.Button(f, L["Calculate"], 90, function() if goalBox then save("goal", num(goalBox:GetText()) or S.goal) end end, true, 20)
    calcB:SetPoint("LEFT", goalBox or gl, "RIGHT", 8, 0)
    -- short labels with the long one as the tip: the row fits the 840 px window (it ran off the pane)
    local stockB = Th.Button(f, "", 190, function() save("stock", not S.stock) end, false, 20); stockB:SetPoint("LEFT", calcB, "RIGHT", 10, 0)
    stockB.tip = L["Use crates and materials from my bags and bank first"]
    local bonusB = Th.Button(f, "", 180, function() save("bonus", not S.bonus) end, false, 20); bonusB:SetPoint("LEFT", stockB, "RIGHT", 6, 0)
    for _, x in ipairs({ gl, goalBox, calcB, stockB, bonusB }) do ctl.calc[#ctl.calc + 1] = x end

    -- the table (left) with sortable column heads; the panel (right)
    local TOP = Y2 - 30
    local area = _G.CreateFrame("Frame", nil, f)
    area:SetPoint("TOPLEFT", PAD, TOP); area:SetPoint("BOTTOMRIGHT", -(RIGHT_W + PAD + 12), 36)
    local tbl = _G.CreateFrame("Frame", nil, area); tbl:SetPoint("TOPLEFT"); tbl:SetPoint("BOTTOMRIGHT")
    local cols, heads, colShown = {}, {}, {}
    local function headBtn(i)
        if heads[i] then return heads[i] end
        local b = Th.Button(tbl, "", 60, nil, false, 18)
        b:SetScript("OnClick", function(self)
            local k, tab = self.key, S.tab
            if S.sort[tab] == k then S.desc[tab] = not S.desc[tab] else S.sort[tab], S.desc[tab] = k, false end
            f:Refresh()
        end)
        heads[i] = b
        return b
    end
    local function cell(d, c)
        local v = d[c.k]
        if c.kind == "coin" then return v and short(v) or "|cff5A5F6A-|r" end
        if c.kind == "badge" then return v and ("|cff" .. (TIER_C[v] or "FFFFFF") .. L[v] .. "|r") or "" end
        if v == nil then return "|cff5A5F6A-|r" end
        return tostring(v)
    end
    local function makeRow(p)
        local r = Th.Row(p, ROW_H)
        r.sub:Hide(); r.val:Hide()
        r.icon:ClearAllPoints(); r.icon:SetSize(20, 20); r.icon:SetPoint("LEFT", 4, 0)
        r.c = {}
        pcall(r.RegisterForClicks, r, "LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn) if self.d and self.d.click then self.d.click(btn) end end)
        r:SetScript("OnEnter", function(self)
            local G, d = _G.GameTooltip, self.d
            if not (G and d and (d.item or d.tip2)) then return end
            G:SetOwner(self, "ANCHOR_RIGHT")
            if d.item then pcall(G.SetHyperlink, G, "item:" .. d.item) end
            if d.tip2 then G:AddLine(d.tip2, 0.6, 0.63, 0.68, true) end
            G:Show()
        end)
        return r
    end
    local function render(r, i)
        local d = S.rows[i]
        r.d = d
        if d.icon then r.icon:Show(); r.icon:SetItem(d.icon, d.q) else r.icon:Hide() end
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", d.icon and 30 or 6, 0); r.name:SetWidth(0)
        r.name:SetText(d.name or "")
        if d.head then Th.SetColor(r.name, Th.C.gold) else local c = d.q and Th.QualityColor(d.q) or Th.C.text; r.name:SetTextColor(c[1], c[2], c[3]) end
        local x = -4
        for k = #cols, 2, -1 do
            local t = r.c[k]
            if not t then t = r:CreateFontString(nil, "OVERLAY", "TorporNum"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); r.c[k] = t end
            t:ClearAllPoints()
            if colShown[k] then
                t:SetWidth(cols[k].w); t:SetPoint("RIGHT", x, 0); t:Show()
                t:SetText(d.head and "" or cell(d, cols[k]))
                x = x - cols[k].w - 6
            else t:Hide() end
        end
        for k = #cols + 1, #r.c do if r.c[k] then r.c[k]:Hide() end end
        r.name:SetPoint("RIGHT", r, "RIGHT", x - 4, 0)
        r.bg:SetShown(d.sel and true or false)
    end
    local list = P.NewList(tbl, "TorporSimFavorTable", 10, ROW_H, makeRow, render, 0, -22, 400).fill(22, 0)
    -- the value columns that fit the table (UI harness 4.20: at 840 px Skill ran into the name head); the left-most go first,
    -- the last two (the answer: Profit, Per Favor) stay
    local function setCols(c)
        cols = c
        local widths, drop = {}, {}
        for k = 2, #c do widths[k - 1] = c[k].w; if k < #c - 1 then drop[#drop + 1] = k - 1 end end
        local fit = Th.FitCols(widths, (tonumber(tbl:GetWidth()) or 0) - 26, 120, drop, 6)
        colShown = {}
        for k = 2, #c do colShown[k] = fit[k - 1] end
        local x = -26
        for k = #c, 2, -1 do
            local b = headBtn(k)
            b.key = c[k].k
            local s = S.sort[S.tab] == c[k].k and (S.desc[S.tab] and " v" or " ^") or ""
            b:SetText(L[c[k].label] .. s); b:ClearAllPoints()
            if colShown[k] then b:SetWidth(c[k].w + 4); b:SetPoint("TOPRIGHT", x + 2, 0); x = x - c[k].w - 6; b:Show() else b:Hide() end
        end
        local b = headBtn(1)
        b.key = c[1].k
        b:SetText(L[c[1].label] .. (S.sort[S.tab] == c[1].k and (S.desc[S.tab] and " v" or " ^") or "")); b:ClearAllPoints()
        local tw = tonumber(tbl:GetWidth()) or 0
        b:SetPoint("TOPLEFT", 0, 0); b:SetWidth(tw > 0 and math.max(80, math.min(160, tw + x - 4)) or 160); b:Show()
        for k = #c + 1, #heads do heads[k]:Hide() end
    end
    -- overview cards over the table (the table moves under them)
    local cards = {}
    local function card(i)
        if cards[i] then return cards[i] end
        local c = _G.CreateFrame("Button", nil, area, "BackdropTemplate")
        Th.Backdrop(c, Th.C.panel2 or Th.C.bg, Th.C.border)
        local hl = Th.Fill(c, { 1, 1, 1, 0.08 }, "HIGHLIGHT"); hl:SetAllPoints()
        c.sel = Th.Fill(c, { 0.94, 0.72, 0.22, 0.18 }, "BACKGROUND"); c.sel:SetAllPoints(); c.sel:Hide()
        c.icon = c:CreateTexture(nil, "ARTWORK"); c.icon:SetSize(30, 30); c.icon:SetPoint("LEFT", 8, 0); c.icon:SetTexCoord(.08, .92, .08, .92)
        c.name = c:CreateFontString(nil, "OVERLAY", "TorporBody"); c.name:SetPoint("TOPLEFT", c.icon, "TOPRIGHT", 8, -1); c.name:SetPoint("RIGHT", -4, 0); c.name:SetJustifyH("LEFT"); c.name:SetWordWrap(false)
        c.n = c:CreateFontString(nil, "OVERLAY", "TorporMuted"); c.n:SetPoint("BOTTOMLEFT", c.icon, "BOTTOMRIGHT", 8, 1); c.n:SetJustifyH("LEFT")
        c:SetScript("OnClick", function(self) S.prof = S.prof ~= self.prof and self.prof or nil; f:Refresh() end)
        cards[i] = c
        return c
    end
    local cardHead = Th.Heading(area, L["Favor recipes by profession"], 12); cardHead:SetPoint("TOPLEFT", 0, 0)
    area:SetScript("OnSizeChanged", function() if S.tab == "overview" and f.Refresh then f:Refresh() end end)

    -- right panel: gold headings, label / value rows, wrapped notes, a map button at a marked line
    local panel = Th.Panel(f, Th.C.panel2 or Th.C.bg, Th.C.border)
    panel:SetPoint("TOPRIGHT", -PAD, TOP); panel:SetPoint("BOTTOMRIGHT", -PAD, 36); panel:SetWidth(RIGHT_W)
    local pool, used, rulePool, rules = {}, 0, {}, 0
    local function fs(font)
        used = used + 1
        local t = pool[used]
        if not t then t = { l = panel:CreateFontString(nil, "OVERLAY", "TorporBody"), v = panel:CreateFontString(nil, "OVERLAY", "TorporNum") }; pool[used] = t end
        t.l:SetFontObject(font or "TorporBody"); t.l:ClearAllPoints(); t.v:ClearAllPoints(); t.l:Show(); t.v:Show(); t.l:SetText(""); t.v:SetText("")
        t.l:SetWordWrap(false); t.l:SetJustifyH("LEFT"); t.v:SetJustifyH("RIGHT")
        return t
    end
    local mapB = Th.Button(panel, L["Show on map"], 120, function() if S.pins then pin(S.pins) end end, false, 20)
    local function paintPanel(lines)
        for i = 1, used do pool[i].l:Hide(); pool[i].v:Hide() end
        for i = 1, rules do rulePool[i]:Hide() end
        used, rules = 0, 0
        mapB:Hide()
        local y, W = -10, RIGHT_W - 24
        for _, ln in ipairs(lines) do
            if ln.h then
                if y < -10 then y = y - 8 end
                local t = fs("TorporBody"); t.l:SetPoint("TOPLEFT", 12, y); t.l:SetText("|cffF0B938" .. ln.h .. "|r"); y = y - 18
                rules = rules + 1
                local r = rulePool[rules]
                if not r then r = Th.Fill(panel, Th.C.border); r:SetHeight(1); rulePool[rules] = r end
                r:ClearAllPoints(); r:SetPoint("TOPLEFT", 12, y + 1); r:SetWidth(W); r:Show(); y = y - 6
            elseif ln.t then
                local t = fs("TorporMuted"); t.l:SetPoint("TOPLEFT", 12, y); t.l:SetWidth(W); t.l:SetWordWrap(true); t.l:SetText(ln.t)
                y = y - max(14, (tonumber(t.l:GetStringHeight()) or 14)) - 4
            elseif ln.map then
                mapB:ClearAllPoints(); mapB:SetPoint("TOPLEFT", 12, y - 2); mapB:Show(); y = y - 28
            else
                local t = fs(ln.muted and "TorporMuted" or "TorporBody")
                t.l:SetText(ln.l or ""); t.v:SetText(ln.v or "")
                Th.MoneyRow(panel, t.l, t.v, 12 + (ln.indent or 0), y, W - (ln.indent or 0)) -- the label gives way to the value, 8 px between (F008)
                y = y - 16
            end
        end
    end
    -- footer: the status line left, actions right
    local foot = Th.Text(f, "", Th.C.muted); foot:SetPoint("BOTTOMLEFT", PAD + 4, 12); foot:SetWordWrap(false)
    local tsmB = Th.Button(f, L["Copy for TSM"], 110, function()
        if not S.tsm then return end
        local ok = _G.ChatFrame_OpenChat and pcall(_G.ChatFrame_OpenChat, S.tsm)
        if not ok then print(S.tsm) end
    end, false, 22); tsmB:SetPoint("BOTTOMRIGHT", -PAD, 6)
    tsmB.tip = L["A TSM group import string of these item ids (opens the chat line: select it and copy)"]
    local toList = Th.Button(f, L["Add to shopping list"], 150, function() if S.addAll then S.addAll() end end, true, 22); toList:SetPoint("RIGHT", tsmB, "LEFT", -6, 0)
    local planB = Th.Button(f, L["Save plan"], 90, function() if S.makePlan then S.makePlan(); f:Refresh() end end, false, 22); planB:SetPoint("RIGHT", toList, "LEFT", -6, 0)
    planB.tip = L["Keep this writ plan: its goods left to buy and its runs log"]
    local routeB = Th.Button(f, L["Route"], 70, function()
        local list = {}
        for _, st in ipairs(F.PlanRoute()) do list[#list + 1] = { zone = st.zone, x = st.x, y = st.y, text = st.n } end
        if #list > 0 then pin(list) end
    end, false, 22); routeB:SetPoint("RIGHT", planB, "LEFT", -6, 0)
    routeB.tip = L["Hand-in route of the saved plan: nearest customer first"]
    foot:SetPoint("RIGHT", routeB, "LEFT", -12, 0)
    local function sortRows(rows) local k = S.sort[S.tab]; if k then F.SortRows(rows, k, S.desc[S.tab]) end return rows end
    local M = ns.Market
    local function nameOf(id) return M and M.NameOf and M.NameOf(id) or ("#" .. tostring(id)) end
    local function qOf(id) local CP = ns.Compat; return CP and CP.ItemInfo and select(3, pc(CP.ItemInfo, id)) or nil end
    local function iconOf(id) local CP = ns.Compat; return CP and CP.ItemInfo and select(10, pc(CP.ItemInfo, id)) or nil end

    local function overview()
        local d, rec = F.Data(), adb().recipes or {}
        local CB = ns.Crafts
        local cd = CB and CB.Data and CB.Data()
        local craftOf = {}
        for pname, p in pairs(cd and cd.profs or {}) do for _, r in ipairs(p.recipes or {}) do if r.ri then craftOf[r.ri] = { r = r, prof = pname } end end end
        -- cards, 4 a row
        local list_ = F.Cards(d and d.recipes)
        local aw = tonumber(area:GetWidth()) or 600
        local cw = max(90, floor((aw - 3 * 8) / 4))
        for i, x in ipairs(list_) do
            local c = card(i)
            c.prof = x.prof
            c:SetSize(cw, 46); c:ClearAllPoints(); c:SetPoint("TOPLEFT", ((i - 1) % 4) * (cw + 8), -22 - floor((i - 1) / 4) * 54)
            c.icon:SetTexture("Interface\\Icons\\" .. (PROF_ICON[x.prof] or "INV_Misc_QuestionMark"))
            c.name:SetText(L[x.prof]); c.n:SetText(string.format(L["%d Favor recipes"], x.n)); c.sel:SetShown(S.prof == x.prof)
            c:Show()
        end
        for i = #list_ + 1, #cards do cards[i]:Hide() end
        cardHead:Show()
        local nrow = max(1, ceil(#list_ / 4))
        tbl:ClearAllPoints(); tbl:SetPoint("TOPLEFT", 0, -22 - nrow * 54 - 8); tbl:SetPoint("BOTTOMRIGHT")
        setCols({ { k = "name", label = S.prof and (S.prof .. " recipes") or "Pick a profession above" }, { k = "req", label = "Skill", w = 40 },
            { k = "known", label = "Known", w = 56 }, { k = "favor", label = "Favor", w = 44 }, { k = "profit", label = "Profit", w = 70, kind = "coin" } })
        local rows = {}
        local known = CB and CB.Known and select(1, pc(CB.Known)) or {}
        local e = env()
        local ranks = CB and CB.MyRanks and CB.MyRanks() or {}
        for _, x in ipairs(d and d.recipes or {}) do
            if x.prof == S.prof then
                local co = craftOf[x.ri]
                local isKnown = co and CB.WhoKnows and known[x.prof] and pc(CB.WhoKnows, known[x.prof], co.r) == ""
                local b = co and e and CB.Breakdown and pc(CB.Breakdown, co.r, x.prof, e, ranks)
                rows[#rows + 1] = { id = x.ri, item = x.ri or x.i, icon = iconOf(x.i) or iconOf(x.ri), q = qOf(x.i), name = x.n, req = x.req,
                    known = isKnown and ("|cff4CC26A" .. L["known"] .. "|r") or L["no"], favor = rec[x.ri] and rec[x.ri].f or nil, profit = b and b.profit or nil }
            end
        end
        S.rows = sortRows(rows)
        -- right panel
        local A = ns.AH
        local side_ = (A and A.Mine and pc(A.Mine)) or "Alliance"
        local ti
        for _, t in ipairs(d and d.turnin or {}) do if t.side == side_ then ti = t end end
        S.pins = ti and { { zone = ti.zone, x = ti.x, y = ti.y, text = ti.n } } or nil
        local have = F.Have()
        local lines = { { h = L["Merchant's Favor"] }, { l = L["You have"], v = have and tostring(have) or "?" },
            { h = L["How to get Merchant's Favor"] },
            { l = L["1. Loot a Waylaid Crate while questing"] }, { l = L["2. Right-click it to see the shipment"] },
            { l = L["3. Fill ONE of its bundles"] }, { l = L["4. Turn the sealed crate in"] }, { l = L["5. Spend Favor at the quartermasters"] },
            { h = L["Turn-in"] },
            { l = ti and ti.n or L["location not known yet"], v = ti and string.format("%.1f, %.1f", ti.x, ti.y) or "" },
            { l = ti and L[ti.zone] or "", muted = true, v = side_ == "Alliance" and L["Three Corners"] or "" },
        }
        if S.pins then lines[#lines + 1] = { map = true } end
        lines[#lines + 1] = { h = L["Crate rewards (Favor)"] }
        lines[#lines + 1] = { l = L["Tier"], v = L["gathered / crafted"], muted = true }
        local tf, seen = {}, adb().seen or {}
        for _, c in ipairs(d and d.crates or {}) do if num(c.favor) then tf[c.tier] = tf[c.tier] or {}; tf[c.tier][c.made and 2 or 1] = c.favor end end
        for _, t in ipairs({ "Apprentice", "Journeyman", "Expert", "Artisan" }) do
            local x = tf[t] or {}
            lines[#lines + 1] = { l = "|cff" .. TIER_C[t] .. L[t] .. "|r", v = string.format("%s / %s", x[1] or "-", x[2] or "-") .. (seen[t] and string.format(L[" (you: %d)"], seen[t]) or "") }
        end
        paintPanel(lines)
        S.addAll, S.tsm = nil, nil
        foot:SetText(not d and (ns.GD and ns.GD.INSTALL or L["Install TorporSim_Guild for the Favor data"]) or string.format(L["%d Favor recipes in %d professions"], #(d.recipes or {}), #list_))
    end

    local function calculator()
        F.useStock = S.stock -- the bundle's materials in your bags and bank are free too
        local crates = F.CrateRows()
        setCols({ { k = "name", label = "Crate / cheapest bundle" }, { k = "onAH", label = "On AH", w = 40 }, { k = "favor", label = "Favor", w = 40 },
            { k = "price", label = "Crate", w = 60, kind = "coin" }, { k = "bundle", label = "Bundle", w = 60, kind = "coin" },
            { k = "total", label = "Total", w = 64, kind = "coin" }, { k = "per", label = "Per Favor", w = 60, kind = "coin" } })
        local rows, priced, best = {}, 0, nil
        for _, c in ipairs(crates) do
            if c.per then priced = priced + 1; best = best or c end
            local cid = c.id
            local pickN = c.pick and nameOf(c.pick.id) or nil
            rows[#rows + 1] = { id = c.id, item = c.id, icon = iconOf(c.id) or CRATE_ICON, q = qOf(c.id),
                name = c.n:gsub("^Waylaid Crate: ", "") .. (pickN and string.format("  |cff9AA0AD%d x %s|r", c.pick.n, pickN) or "")
                    .. (c.make and ("  |cff4CC26A" .. L["Make"] .. "|r") or "") .. (c.stock > 0 and string.format("  |cffF0B938" .. L["%d in bags"] .. "|r", c.stock) or ""),
                onAH = c.onAH, favor = c.favor, price = c.price, bundle = c.bundle, total = c.total, per = c.per,
                tip2 = L["Right-click: search the AH for the crate; Shift+right-click: for its bundle"],
                click = function(btn) if btn == "RightButton" then searchAH((_G.IsShiftKeyDown and _G.IsShiftKeyDown() and c.pick) and c.pick.id or cid) end end }
        end
        S.rows = sortRows(rows)
        local have = F.Have() or 0
        local plan = F.Plan(crates, S.goal, { bonus = S.bonus, stock = S.stock })
        local lines = { { h = L["Your Favor goal"] }, { l = L["Goal"], v = tostring(S.goal) }, { l = L["You have"], v = tostring(have) },
            { l = L["Still to go"], v = tostring(max(0, S.goal - have)) } }
        if plan.favor > 0 then
            lines[#lines + 1] = { h = L["Cheapest way"] }
            lines[#lines + 1] = { l = string.format(L["%d Favor for"], floor(plan.favor)), v = short(plan.cost) }
            lines[#lines + 1] = { l = L["per Favor"], v = short(plan.perFavor) }
            lines[#lines + 1] = { h = L["Crates to fill"] }
            for _, l in ipairs(plan.lines) do
                lines[#lines + 1] = { l = string.format("%d x %s", l.n, nameOf(l.id):gsub("^Waylaid Crate: ", "")) .. (l.stock > 0 and string.format(L[" (%d yours)"], l.stock) or ""), v = short(l.cost) }
            end
            if plan.short then lines[#lines + 1] = { t = "|cffFF9F1C" .. L["The crates on the AH do not reach the goal"] .. "|r" } end
        else
            lines[#lines + 1] = { t = L["No crate has a price yet: scan the auction house."] }
        end
        paintPanel(lines)
        S.addAll = function()
            local Sh = ns.Shop
            if not Sh then return end
            for _, l in ipairs(plan.lines) do if l.n - l.stock > 0 then Sh.AddItem(l.id, l.n - l.stock, "manual", L["Merchant's Favor goal"]) end end
        end
        local ids = {}
        for _, c in ipairs(crates) do ids[#ids + 1] = c.id end
        S.tsm = F.TSMString(ids)
        local st = ns.AH and ns.AH.Latest and pc(ns.AH.Latest)
        local age = type(st) == "table" and num(st.at) and (now() - st.at) or nil
        foot:SetText(string.format(L["%d crates priced%s · scan %s"], priced, best and string.format(L[", cheapest Favor %s each"], short(best.per)) or "",
            age and string.format(L["%s old"], F.Dur(age)) or L["none yet"]))
        if goalBox and not goalBox:HasFocus() then goalBox:SetText(tostring(S.goal)) end
        stockB:SetText((S.stock and "|cff4CC26A[x]|r " or "[ ] ") .. L["Use my bags and bank first"])
        bonusB:SetText((S.bonus and "|cff4CC26A[x]|r " or "[ ] ") .. L["Performance Bonus (+15%)"])
    end

    local function writs()
        local ws = F.WritRows()
        local done = F.Done()
        local value, fname = F.Rep()
        local need = F.GoalRep(S.rgoal, value)
        setCols({ { k = "askN", label = "Writ asks for" }, { k = "tier", label = "Tier", w = 70, kind = "badge" }, { k = "onAH", label = "On AH", w = 40 },
            { k = "rep", label = "Rep", w = 34 }, { k = "wp", label = "Writ", w = 56, kind = "coin" }, { k = "ip", label = "Item", w = 56, kind = "coin" },
            { k = "cost", label = "Total", w = 60, kind = "coin" }, { k = "per", label = "Per rep", w = 54, kind = "coin" } })
        local priced, best = 0, nil
        for _, w in ipairs(ws) do if w.per then priced = priced + 1; best = best or w end end
        local rows = {}
        for _, w in ipairs(F.Filter(sortRows(ws), S.find, S.group)) do
            if w.head then rows[#rows + 1] = { head = true, name = "|cff" .. (TIER_C[w.head] or "FFFFFF") .. L[w.head] .. "|r " .. L["writs"] }
            else
                local wid, ask = w.id, w.ask
                rows[#rows + 1] = { id = w.id, item = w.ask, icon = iconOf(w.ask), q = qOf(w.ask),
                    name = (w.askN or ("#" .. w.ask)) .. (done[w.id] and ("  |cff9AA0AD" .. L["done today"] .. "|r") or ""),
                    tier = w.tier, onAH = w.onAH, rep = w.rep, wp = w.wp, ip = w.ip, cost = w.cost, per = w.per, sel = S.pick == w.id,
                    tip2 = L["Click: how it adds up · right-click: search the AH for the item, Shift: for the writ"],
                    click = function(btn)
                        if btn == "RightButton" then searchAH((_G.IsShiftKeyDown and _G.IsShiftKeyDown()) and wid or ask); return end
                        S.pick = wid; f:Refresh()
                    end }
            end
        end
        S.rows = rows
        local plans = F.WritPlans(ws, need, done, S.within)
        local lines = { { h = string.format(L["%s with %s"], L[S.rgoal], fname) }, { l = L["Now"], v = tostring(value) }, { l = L["Still to go"], v = tostring(need) } }
        for _, tr in ipairs(F.WRIT_TIERS) do lines[#lines + 1] = { indent = 8, muted = true, l = string.format(L["%s writs (%d rep, %s)"], L[tr[1]], tr[2], F.WritGold(tr)), v = tostring(ceil(need / tr[2])) } end
        lines[#lines + 1] = { h = L["Buying writs and items"] }
        local function pl(label, p) lines[#lines + 1] = { l = label, v = p and string.format("%dd · %s", p.days, short(p.cost)) or "|cff9AA0AD-|r" } end
        if plans then
            pl(L["Quickest"], plans.quickest)
            pl(string.format(L["Within %d days"], plans.withinDays), plans.within)
            pl(L["Cheapest"], plans.cheapest)
            if not plans.within then lines[#lines + 1] = { t = string.format(L["Needs at least %d days"], plans.quickest.days) } end
            local p = plans.within or plans.quickest
            lines[#lines + 1] = { h = plans.within and string.format(L["Within %d days, per day"], plans.withinDays) or L["Quickest, per day"] }
            for dd = 1, min(p.days, 3) do local x = p.perDay[dd]; if x then lines[#lines + 1] = { l = string.format(L["Day %d: %d writs"], dd, x.n), v = short(x.cost) } end end
            if p.days > 3 then lines[#lines + 1] = { l = "...", muted = true } end
            lines[#lines + 1] = { t = L["Each writ turns in once a day; writs done today wait for tomorrow."] }
        else lines[#lines + 1] = { t = need <= 0 and L["Goal reached"] or L["No writ priced yet: scan the auction house."] } end
        local pk
        for _, w in ipairs(ws) do if w.id == S.pick then pk = w end end
        lines[#lines + 1] = { h = L["Pick a writ"] }
        if pk then
            lines[#lines + 1] = { l = L["Writ"], v = short(pk.wp) }
            lines[#lines + 1] = { l = pk.askN or "?", v = short(pk.ip) }
            lines[#lines + 1] = { l = L["Total"], v = short(pk.cost) }
            lines[#lines + 1] = { l = string.format(L["%d rep, per rep"], pk.rep), v = pk.per and short(pk.per) or "-" }
            if pk.npc then lines[#lines + 1] = { l = pk.npc.n or "?", v = string.format("%.1f, %.1f", pk.npc.x, pk.npc.y), muted = true }; lines[#lines + 1] = { map = true } end
            S.pins = pk.npc and { { zone = pk.npc.zone, x = pk.npc.x, y = pk.npc.y, text = pk.npc.n } } or nil
        else lines[#lines + 1] = { t = L["Click a row to see how it adds up"] }; S.pins = nil end
        -- F150: the plan of this character, the goods left to buy and the carried writs with the rank they bring
        local mine = F.PlanNow(need, nil, ws)
        S.makePlan = function() F.StartPlan("writ", mine.orders, now()) end
        lines[#lines + 1] = { h = L["Writ plan"] }
        lines[#lines + 1] = { l = string.format(L["%d writs"], #mine.orders), v = short(mine.cost) }
        if mine.unpriced > 0 then lines[#lines + 1] = { muted = true, l = string.format(L["%d could not be priced"], mine.unpriced) } end
        local saved = cdb().plan
        if saved then
            local lf = F.LeftNow(true)
            lines[#lines + 1] = { l = L["Left to buy"], v = string.format(L["%d goods"], lf.units) }
        end
        local have, carried, nCar = {}, {}, 0
        for _, w in ipairs(ws) do if count(w.id) > 0 then carried[w.id] = true; nCar = nCar + 1; have[w.ask] = { bags = count(w.ask) } end end
        if nCar > 0 then
            local st = F.Strip(ws, carried, have, value)
            lines[#lines + 1] = { l = string.format(L["%d writs carried: +%d rep"], nCar, st.rep), v = L[st.rank] }
        end
        paintPanel(lines)
        local cp = plans and (plans.within or plans.quickest)
        S.addAll = function()
            local Sh = ns.Shop
            if not (Sh and cp) then return end
            for _, w in ipairs(ws) do local n = cp.count[w.id]; if n then Sh.AddItem(w.id, n, "manual", L["Craftsman's Writs"]); Sh.AddItem(w.ask, n, "manual", L["Craftsman's Writs"]) end end
        end
        local ids = {}
        for _, w in ipairs(ws) do ids[#ids + 1] = w.id end
        S.tsm = F.TSMString(ids)
        local doneN = 0
        for _ in pairs(done) do doneN = doneN + 1 end
        local ri = F.ResetIn()
        foot:SetText(string.format(L["%d writs priced%s · done today: %d of %d · new orders in: %s"], priced, best and string.format(L[", cheapest reputation %s each"], short(best.per)) or "", doneN, #ws, ri and F.Dur(ri) or "?"))
        goalDD.Paint(); groupDD.Paint()
        if withinBox and not withinBox:HasFocus() then withinBox:SetText(tostring(S.within)) end
    end

    function f.Refresh()
        local ok, err = xpcall(function()
            for k, b in pairs(tabs) do b:SetText((k == S.tab and "|cffF0B938" or "") .. L[k == "overview" and "Overview" or k == "calc" and "Calculator" or "Craftsman's Writs"] .. (k == S.tab and "|r" or "")) end
            for k, l in pairs(ctl) do for _, x in ipairs(l) do x:SetShown(k == S.tab) end end
            goalDD.menu:Hide(); groupDD.menu:Hide()
            if S.tab ~= "overview" then
                for _, c in ipairs(cards) do c:Hide() end
                cardHead:Hide()
                tbl:ClearAllPoints(); tbl:SetPoint("TOPLEFT"); tbl:SetPoint("BOTTOMRIGHT")
            end
            if S.tab == "calc" then calculator() elseif S.tab == "writs" then writs() else overview() end
            toList:SetShown(S.addAll ~= nil); tsmB:SetShown(S.tsm ~= nil)
            planB:SetShown(S.tab == "writs" and S.makePlan ~= nil); routeB:SetShown(S.tab == "writs" and cdb().plan ~= nil)
            list.update(#S.rows)
        end, function(e) return tostring(e) .. (debug and debug.traceback and ("\n" .. debug.traceback()) or "") end)
        f.err = not ok and err or nil -- tests read it
    end
    F.page = f
    return f
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MERCHANT_SHOW", "QUEST_TURNED_IN", "CURRENCY_DISPLAY_UPDATE" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, a1, a2, a3)
        pcall(function()
            if e == "MERCHANT_SHOW" then F.ReadMerchant()
            elseif e == "QUEST_TURNED_IN" then F.OnTurnIn(num(a1))
            elseif e == "CURRENCY_DISPLAY_UPDATE" then F.OnCurrency(a1, a3) end
            if F.page and F.page:IsVisible() then F.page:Refresh() end
        end)
    end)
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("favor", L["Favor & Writs"], function(pane) pg = F.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
