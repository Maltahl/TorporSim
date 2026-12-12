-- TorporSim: auction house tools, docked under the market trend panel of the AH window (Market.lua). Written from scratch; the ideas
-- (post at lowest minus a copper, cancel undercut, sniper, shopping list, ledger, vendor-or-auction hint) are common AH practice.
-- Rules are pure functions (tested); every client call runs under pcall. One click = one action: Post, Cancel and Next each do
-- exactly one protected call from the button's own click. Nothing buys, posts or cancels by itself.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.AuctionTools = A

local DAY, CUT = 86400, 0.05
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i, j, k, l, m, n, o, p, q, r = pcall(f, ...); if ok then return a, b, c, d, e, g, h, i, j, k, l, m, n, o, p, q, r end end
local function num(v) v = tonumber(v); if v and v == v then return v end end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function db() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
local function M() return ns.Market end

---------------------------------------------------------------- price rules (pure)
-- own auctions {{id, unit, ref}} whose unit buyout is above the cheapest one now (lowestById[id]); -> {{id, unit, ref, newPrice}}
function A.Undercut(mine, lowestById)
    local out = {}
    for _, a in ipairs(mine) do
        local low = lowestById[a.id]
        if low and a.unit > low then out[#out + 1] = { id = a.id, unit = a.unit, ref = a.ref, newPrice = low - 1 } end
    end
    return out
end
function A.IsDeal(price, median, pct)
    price, median = num(price), num(median)
    return price and median and median > 0 and price > 0 and price <= median * (pct or 70) / 100 or false
end
-- crafting/selling maths: profit after the AH cut; mats = {{price, n}}; unknown price counts as 0 and flags `partial`
function A.Profit(sell, mats)
    local cost, partial = 0, false
    for _, m in ipairs(mats) do
        if m[1] then cost = cost + m[1] * m[2] else partial = true end
    end
    return math.floor((num(sell) or 0) * (1 - CUT)) - cost, cost, partial
end
function A.VendorBetter(vendor, price) vendor, price = num(vendor), num(price); return vendor and price and vendor > price * (1 - CUT) or false end

---------------------------------------------------------------- ledger
-- TorporSimDB.ledger is shared with Ledger.lua (its ev/days/visits keys): make sure our two keys exist even when Ledger made the table
local function ledger()
    local d = db()
    local l = type(d.ledger) == "table" and d.ledger or {}
    d.ledger, l.rows, l.seen = l, type(l.rows) == "table" and l.rows or {}, type(l.seen) == "table" and l.seen or {}
    return l
end
-- one mail: dedupe key (same mail seen again on every inbox refresh) -> true when recorded
function A.Record(kind, name, copper, t, key)
    local lg = ledger()
    if key then
        if lg.seen[key] then return false end
        lg.seen[key] = t
    end
    lg.rows[#lg.rows + 1] = { t = t, kind = kind, name = name, c = math.floor(num(copper) or 0) }
    if kind == "sold" and ns.Journey and ns.Journey.Note then pcall(ns.Journey.Note, "ah_sale", num(copper) or 0, name) end -- F146 personal record, local
    if #lg.rows > 2000 then table.remove(lg.rows, 1) end -- ponytail: 2000 rows; older ones fold into nothing, add monthly totals if needed
    local n = 0
    for _ in pairs(lg.seen) do n = n + 1 end
    if n > 3000 then lg.seen = {} end
    return true
end
-- net copper per day (sold - bought), oldest first, as chart points {d, v, v, 0}
function A.Daily(rows, days)
    local by, last = {}, math.floor(now() / DAY)
    for _, r in ipairs(rows) do
        local d = math.floor(r.t / DAY)
        if d > last - days then by[d] = (by[d] or 0) + (r.kind == "sold" and r.c or r.kind == "bought" and -r.c or 0) end
    end
    local out = {}
    for d = last - days + 1, last do local v = by[d] or 0; out[#out + 1] = { d, v, v, 0 } end
    return out
end
function A.Totals(rows) -- -> {[name] = {sold, bought, expired}} and a grand net
    local by, net = {}, 0
    for _, r in ipairs(rows) do
        local e = by[r.name] or { sold = 0, bought = 0, expired = 0 }
        by[r.name] = e
        if r.kind == "sold" then e.sold = e.sold + r.c; net = net + r.c
        elseif r.kind == "bought" then e.bought = e.bought + r.c; net = net - r.c
        elseif r.kind == "expired" then e.expired = e.expired + 1 end
    end
    return by, net
end
-- AH letters through Mailbox.lua's one reader and classifier (F363; localised subjects): sold / bought / expired (+ cancelled) / outbid
local AH_KIND = { ah_sold = "sold", ah_won = "bought", ah_expired = "expired", ah_cancelled = "expired", ah_outbid = "outbid" }
function A.ScanMail()
    local MB = ns.Mailbox
    local letters = MB and MB.Letters() or {}
    db().cancelMail = { n = A.CancelledMailCount(letters), at = now(), c = A.Me() } -- F381: the hint at the AH reads this, the mailbox is not open there
    for k, m in ipairs(letters) do
        local kind = AH_KIND[m.kind]
        if k > 50 then break end
        if kind then
            local c = m.money
            if kind == "bought" then local _, _, _, bid = pc(_G.GetInboxInvoiceInfo, m.i); c = num(bid) or 0 end
            local t = now()
            A.Record(kind, m.item or m.subject, c, t, m.subject .. "|" .. m.sender .. "|" .. c .. "|" .. math.floor((t + m.days * DAY) / 1800))
        end
    end
end

---------------------------------------------------------------- client reads
-- the posting price of item id: the shared rule (PriceRule.lua: max(average, lowest - 1c), My price wins); ah nil = the open one.
-- -> {price, reason} or nil, the saved stack settings
function A.Plan(id, ah)
    local d = db()
    d.post = type(d.post) == "table" and d.post or {}
    local R = ns.PriceRule
    local price, s = nil, nil
    if R and R.Suggest then price, s = R.Suggest(id, ah) end
    return price and { price = price, reason = R.Reason and R.Reason(s) or nil } or nil, d.post[id] or {}
end
-- own active auctions -> {{id, unit, qty, ref}}. Forever has only C_AuctionHouse (the legacy owner list, GetAuctionItemInfo, is absent);
-- a sold one (status 1) stays in the list until the mail comes and cannot be cancelled
function A.Owned()
    local out, C = {}, _G.C_AuctionHouse
    if not (type(C) == "table" and C.GetOwnedAuctions) then return out end
    for _, a in ipairs(pc(C.GetOwnedAuctions) or {}) do
        local id, q = type(a) == "table" and type(a.itemKey) == "table" and a.itemKey.itemID, math.max(1, num(a.quantity) or 1)
        if id and (num(a.status) or 0) ~= 1 and num(a.buyoutAmount) and a.buyoutAmount > 0 then out[#out + 1] = { id = id, unit = math.floor(a.buyoutAmount / q), qty = q, ref = a.auctionID, bid = (num(a.bidAmount) or 0) > 0 or (a.bidder ~= nil and a.bidder ~= "") or nil } end
    end
    return out
end
-- the scan holds your own listings: take them out of its tiers so your cheaper auction never "undercuts" your dearer one.
-- mine = {{id, unit, qty}} active; st = a scan. -> others(id): lowest unit of the others (nil: nobody else), their tiers
-- {unit, qty, ...}, and whether the scan had tiers for it (without: its min, own listings and all). ponytail: an auction posted after the scan is taken out too, which can hide
-- others at exactly your price until the next scan.
function A.Others(mine, st)
    local items = type(st) == "table" and type(st.items) == "table" and st.items or {}
    local dist = type(st) == "table" and type(st.dist) == "table" and st.dist or {}
    local own = {}
    for _, a in ipairs(mine) do
        if a.id and a.unit then own[a.id] = own[a.id] or {}; own[a.id][a.unit] = (own[a.id][a.unit] or 0) + (a.qty or 1) end
    end
    return function(id)
        local d = type(dist[id]) == "table" and dist[id] or nil
        if not d then return type(items[id]) == "table" and num(items[id].min) or nil, {}, false end
        local left, tiers, low = {}, {}, nil
        for u, q in pairs(own[id] or {}) do left[u] = q end
        for i = 1, #d - 1, 2 do
            local u, q = num(d[i]), num(d[i + 1]) or 0
            if u then
                local take = math.min(q, left[u] or 0)
                left[u], q = (left[u] or 0) - take, q - take
                if q > 0 then tiers[#tiers + 1] = u; tiers[#tiers + 1] = q; low = low and math.min(low, u) or u end
            end
        end
        return low, tiers, true
    end
end
function A.UndercutNow()
    local low, st, mine = {}, ns.AH and ns.AH.Latest and ns.AH.Latest(), A.Owned()
    local others = A.Others(mine, st)
    for _, a in ipairs(mine) do low[a.id] = others(a.id) end
    return A.Undercut(mine, low)
end
-- My Auctions (F189): owned = C_AuctionHouse.GetOwnedAuctions(); st = the last scan of this AH ({items[id].min, dist[id] = flat
-- {unit, qty, ...}}, own listings included); o = {sold7}. -> rows {id, ref, qty, unit, left (s), status, pct, lowest, ahead}
-- (undercut first, then by time left) and counters {auctions, undercut, listed (copper), sold7}.
-- status: "sold" | "undercut" (the lowest is under yours: pct = how far, ahead = items listed under you) | "matched" (others list at
-- your price) | "lowest" (yours alone at the lowest, or under the scan) | "unknown" (not in the scan). From the last scan, not live.
A.STATUS_ORDER = { undercut = 1, matched = 2, lowest = 3, unknown = 4, sold = 5 }
function A.MyAuctions(owned, st, o)
    o = o or {}
    owned = type(owned) == "table" and owned or {}
    local active = {}
    for _, a in ipairs(owned) do
        local id, q = type(a) == "table" and type(a.itemKey) == "table" and num(a.itemKey.itemID), math.max(1, num(a.quantity) or 1)
        if id and (num(a.status) or 0) ~= 1 and num(a.buyoutAmount) then active[#active + 1] = { id = id, unit = math.floor(a.buyoutAmount / q), qty = q } end
    end
    local others = A.Others(active, st)
    local rows, n = {}, { auctions = 0, undercut = 0, listed = 0, sold7 = num(o.sold7) or 0 }
    for _, a in ipairs(owned) do
        local id = type(a) == "table" and type(a.itemKey) == "table" and num(a.itemKey.itemID)
        if id then
            local q = math.max(1, num(a.quantity) or 1)
            local unit = num(a.buyoutAmount) and math.floor(a.buyoutAmount / q) or nil
            local r = { id = id, ref = a.auctionID, qty = q, unit = unit, left = num(a.timeLeftSeconds) }
            local low, d, tiered = others(id)
            r.lowest = low
            if (num(a.status) or 0) == 1 then r.status = "sold"
            else
                n.auctions, n.listed = n.auctions + 1, n.listed + (unit or 0) * q
                if not unit or not (low or tiered) then r.status = "unknown"
                elseif not low then r.status, r.ahead = "lowest", 0 -- nobody else lists it
                elseif low < unit then
                    r.status, r.pct, r.ahead = "undercut", math.floor((unit - low) / unit * 100 + 0.5), 0
                    for i = 1, #d - 1, 2 do if d[i] < unit then r.ahead = r.ahead + d[i + 1] end end
                    n.undercut = n.undercut + 1
                else
                    r.status, r.ahead = (low == unit and tiered) and "matched" or "lowest", 0
                end
            end
            rows[#rows + 1] = r
        end
    end
    table.sort(rows, function(x, y)
        local a, b = A.STATUS_ORDER[x.status], A.STATUS_ORDER[y.status]
        if a ~= b then return a < b end
        if (x.left or 1e9) ~= (y.left or 1e9) then return (x.left or 1e9) < (y.left or 1e9) end
        return (num(x.ref) or 0) < (num(y.ref) or 0)
    end)
    return rows, n
end
-- filter "all" | "undercut" | "sold" | "active"
function A.FilterAuctions(rows, f)
    if not f or f == "all" then return rows end
    local out = {}
    for _, r in ipairs(rows) do if (f == "active" and r.status ~= "sold") or r.status == f then out[#out + 1] = r end end
    return out
end
function A.CancelUndercutText() return string.format(L["Cancel Undercut (%d)"], #A.UndercutNow()) end
-- one click, one cancel. id: an undercut auction of that item first, else any of the player's auctions of it;
-- nil: the first undercut auction of any item (never a fair-priced one)
function A.CancelNext(id)
    local u
    for _, x in ipairs(A.UndercutNow()) do if id == nil or x.id == id then u = x; break end end
    if not u and id ~= nil then for _, x in ipairs(A.Owned()) do if x.id == id then u = x; break end end end
    if not u then return print(id and L["TorporSim: you have no auctions of this item listed"] or L["TorporSim: no undercut auctions"]) end
    local C = _G.C_AuctionHouse
    if type(C) == "table" and C.CancelAuction then pc(C.CancelAuction, u.ref) end
    print(string.format(L["TorporSim: cancelled one auction (%s)"], M() and M().NameOf(u.id) or u.id))
end
-- one click, one post of the focused item from the bags, at the plan price; remembers floor/stack per item
function A.Post()
    local id = M() and M().focus
    if not id then return print(L["TorporSim: hover an item in your bags first"]) end
    local plan, saved = A.Plan(id)
    if not (plan and num(plan.price)) then return print(L["TorporSim: no price for this item yet: scan the auction house first"]) end
    local stack, count = math.max(1, num(saved.stack) or 1), math.max(1, num(saved.num) or 1)
    local bag, slot = ns.FindInBags(id) -- live, at click time: never a snapshot
    if not bag then return print(L["TorporSim: that item is not in your bags"]) end
    local R = ns.PriceRule -- under vendor after the cut: ask first (the popup's Yes is a hardware click and posts)
    if not A.confirmed and R and R.ConfirmBelowVendor and R.ConfirmBelowVendor(id, plan.price, ns.AH and ns.AH.openKey, function() A.confirmed = true; pcall(A.Post); A.confirmed = nil end) then return end
    local G = ns.Groups -- under the item's group min (F376/F288): ask first
    if not A.minOk and G and G.Confirm and G.Confirm(id, plan.price, ns.AH and ns.AH.openKey, function() A.confirmed, A.minOk = true, true; pcall(A.Post); A.confirmed, A.minOk = nil, nil end) then return end
    local C = _G.C_AuctionHouse -- Forever: C_AuctionHouse only (StartAuction is absent)
    if not (type(C) == "table" and C.PostItem and _G.ItemLocation) then return print(L["TorporSim: this client has no C_AuctionHouse.PostItem: use the auction house's Sell tab"]) end
    local loc = _G.ItemLocation:CreateFromBagAndSlot(bag, slot)
    local E = _G.Enum and _G.Enum.ItemCommodityStatus
    -- stackable trade goods are commodities on the modern auction house: PostCommodity takes the unit price, PostItem refuses them
    if E and C.PostCommodity and C.GetItemCommodityStatus and pc(C.GetItemCommodityStatus, loc) == E.Commodity then A.PostNow(true, loc, 2, stack, plan.price)
    else A.PostNow(false, loc, 2, stack, plan.price * stack) end
    local d = db()
    d.post[id] = { floor = saved.floor, stack = stack, num = count, last = plan.price }
    print(string.format(L["TorporSim: posted at %s each%s"], M().Coin(plan.price), plan.warn and L[" (under the 30-day average by more than 25%)"] or ""))
end
-- "Sell all of these" (Crafts detail): one click, one post at the plan price for the open auction house. Commodities: every one in
-- the bags in one PostCommodity; other items: one per click (PostItem takes one location). o (Market > Sell): {price = unit copper,
-- qty = commodity cap, dur = 1/2/3 (12/24/48 h)}. -> the count posted, or nil and why
function A.SellAll(id, o)
    o = o or {}
    local C = _G.C_AuctionHouse
    if not (type(C) == "table" and C.PostItem and _G.ItemLocation) then return print(L["TorporSim: this client has no C_AuctionHouse.PostItem: use the auction house's Sell tab"]) end
    local plan = o.price and { price = num(o.price) } or A.Plan(id)
    local dur = num(o.dur) or 2
    local bag, slot = ns.FindInBags(id) -- live, at click time: never a snapshot
    if not bag or not plan or not num(plan.price) then print(L["TorporSim: that item is not in your bags"]); return nil, L["Not in your bags"] end
    local R = ns.PriceRule -- under vendor after the cut: ask first; Yes posts (o.confirmed)
    if not o.confirmed and R and R.ConfirmBelowVendor and R.ConfirmBelowVendor(id, plan.price, ns.AH and ns.AH.openKey, function()
        local o2 = {}; for k, v in pairs(o) do o2[k] = v end; o2.confirmed = true; A.SellAll(id, o2) end) then
        return nil, L["Below vendor price: confirm first"]
    end
    local G = ns.Groups -- under the item's group min (F376/F288): ask first; Yes posts (o.minOk)
    if not o.minOk and G and G.Confirm and G.Confirm(id, plan.price, ns.AH and ns.AH.openKey, function()
        local o2 = {}; for k, v in pairs(o) do o2[k] = v end; o2.confirmed, o2.minOk = true, true; A.SellAll(id, o2) end) then
        return nil, L["Under your group's min price: confirm first"]
    end
    local loc = _G.ItemLocation:CreateFromBagAndSlot(bag, slot)
    local E = _G.Enum and _G.Enum.ItemCommodityStatus
    local count = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, false)) or 1
    if E and C.PostCommodity and C.GetItemCommodityStatus and pc(C.GetItemCommodityStatus, loc) == E.Commodity then
        count = math.min(count, num(o.qty) or count); A.PostNow(true, loc, dur, count, plan.price)
    else count = 1; A.PostNow(false, loc, dur, 1, plan.price, num(o.bid)) end -- o.bid: F378's bid % (items only)
    local d = db() -- last-post memory (F187): Sell's Up Next shows it
    d.post = type(d.post) == "table" and d.post or {}
    local lp = type(d.post[id]) == "table" and d.post[id] or {}
    lp.last, lp.lastQty, lp.dur, lp.at = plan.price, count, dur, now()
    d.post[id] = lp
    print(string.format(L["TorporSim: posted %d at %s each%s"], count, M().Coin(plan.price), plan.warn and L[" (under the 30-day average by more than 25%)"] or ""))
    return count
end
---------------------------------------------------------------- F378: the post scan's price rule (spec tsm-ah-auctioning.md A3, pure)
-- o = the item's auction operation (Groups.GetOp, defaults filled); v = {min, normal, max, undercut} in copper (nil = no value);
-- list = the sell search now {{unit, qty, mine, seller, left (seconds)}}; ctx = {step (1, or 100 when SupportsCopperValues is false),
-- white = {[lower name] = true}, bags, commodity, expires (in a row), own = {unit} of our active auctions}.
-- -> {post, price, bid, count (auctions), each (quantity per auction), reason}. Items post one per auction (stack size is
-- for commodities' quantity only: ponytail, add item stacks once probe P1/P3 says how PostItem's quantity lists on Forever).
local function coinT(c) local m = M(); return m and m.Coin and m.Coin(c) or (tostring(c) .. "c") end
function A.PostRule(o, v, list, ctx)
    ctx = ctx or {}
    local step = num(ctx.step) or 1
    local out = { post = false, count = 0, each = 0 }
    for _, k in ipairs({ "min", "normal", "max" }) do
        if not num(v[k]) then out.reason = string.format(L["%s has no value"], k); return out end
    end
    local maxEx = num(o.maxExpires) or 0
    if maxEx > 0 and (num(ctx.expires) or 0) >= maxEx then out.reason = string.format(L["expired %d times: not posted"], ctx.expires); return out end
    -- 1-3: competitors only
    local low, short, white = nil, (num(o.ignoreShort) or 0) * 3600, ctx.white or {}
    for _, l in ipairs(list or {}) do
        local u = num(l.unit)
        local ours = l.mine or (type(l.seller) == "string" and white[l.seller:lower()])
        if u and not ours and not (short > 0 and l.left and l.left < short) and not (o.belowMin == "ignore" and u < v.min) then
            low = low and math.min(low, u) or u
        end
    end
    local price, why
    if not low then price, why = v.normal, L["no competition"] -- 4
    else
        local target = low - (num(v.undercut) or 0) -- 5
        target = math.floor(target / step) * step
        local lowT = coinT(low)
        if target < v.min then -- 6
            if o.belowMin == "skip" then out.reason = L["below min: not posted"]; return out end
            if o.belowMin == "normal" then price, why = v.normal, string.format(L["posted at normal (lowest %s)"], lowT)
            else price, why = v.min, string.format(L["posted at min (lowest %s)"], lowT) end
        elseif target > v.max then -- 7
            if o.aboveMax == "skip" then out.reason = L["above max: not posted"]; return out end
            local k = (o.aboveMax == "normal" or o.aboveMax == "min") and o.aboveMax or "max"
            price, why = v[k], string.format(L["posted at %s (lowest %s)"], L[k], lowT)
        else
            price = target
            why = target == low and string.format(L["matched lowest %s"], lowT) or string.format(L["undercut %s"], lowT)
            local ownLow -- 8 (an old auction of ours under min never sets the price)
            for _, u in ipairs(ctx.own or {}) do if num(u) and u >= v.min then ownLow = ownLow and math.min(ownLow, u) or u end end
            if ownLow and ownLow <= target then price, why = ownLow, L["already lowest"] end
        end
    end
    -- the copper step: down, unless that falls under the min
    local p = math.floor(price / step) * step
    if p < v.min then p = math.ceil(price / step) * step end
    out.price, out.reason = p, why
    -- 9: how many auctions, how many each
    local avail = math.floor(num(ctx.bags) or 0) - (num(o.keep) or 0)
    if avail <= 0 then out.reason = string.format(L["nothing to post (keep %d)"], num(o.keep) or 0); return out end
    local cap, ownAt = num(o.postCap) or 0, 0
    for _, u in ipairs(ctx.own or {}) do if num(u) and u <= p then ownAt = ownAt + 1 end end
    local room = cap > 0 and cap - ownAt or math.huge
    if room <= 0 then out.reason = L["post cap reached"]; return out end
    if ctx.commodity then out.count, out.each = 1, avail
    else out.count, out.each = math.min(room, avail), 1 end
    local bp = num(o.bidPct) or 100
    if not ctx.commodity and bp < 100 then out.bid = math.max(1, math.floor(p * bp / 100)) end
    out.post = true
    return out
end
-- auctions of this item that came back in a row (newest ledger rows first, until a sale) -> count
function A.ExpiresInARow(name)
    local n, rows = 0, ledger().rows
    for i = #rows, 1, -1 do
        local r = rows[i]
        if r.name == name then if r.kind == "sold" then break elseif r.kind == "expired" then n = n + 1 end end
    end
    return n
end

---------------------------------------------------------------- F381: cancel scan + repost loop (spec tsm-ah-auctioning.md A5)
-- The verdict on one of our auctions (pure). o = the item's auction operation (nil: none); v = {min, normal, max, undercut};
-- list = the sell search now {{unit, qty, mine, seller, left}}; ctx = {step, white, count = our active auctions of the item (the one
-- judged included), threshold = repost threshold in copper (nil: never repost higher), commodity}; mine = {unit, status}.
-- -> {act = "cancel"|"keep", why, text, gain}. A3 (PostRule) says where we would post now: cancel when a competitor is under us and
-- we would post lower (undercut), or when nobody is under us and we would post at least the threshold higher (repost higher).
-- Sold auctions (status 1) are never cancelled; "keep posted N" keeps the last N of the item.
local function cv(act, why, text, gain) return { act = act, why = why, text = text, gain = gain } end
function A.CancelVerdict(o, v, list, ctx, mine)
    ctx, mine = ctx or {}, mine or {}
    if mine.status == "sold" or num(mine.status) == 1 then return cv("keep", "sold", L["sold: never cancelled"]) end
    if type(o) ~= "table" then return cv("keep", "no operation", L["no operation: keep"]) end
    if mine.bid then return cv("keep", "bid", L["has a bid: keep"]) end
    local unit = num(mine.unit)
    if not unit then return cv("keep", "no price", L["no price: keep"]) end
    if #(list or {}) == 0 then return cv("keep", "no listings", L["no search answer: keep"]) end -- our own auction is always in it
    local step = num(ctx.step) or 1
    local res = A.PostRule(o, v or {}, list or {}, { step = step, white = ctx.white, bags = (num(o.keep) or 0) + 1, commodity = true, own = {}, expires = 0 })
    if res.reason and res.reason:find("has no value", 1, true) then return cv("keep", "no price", L["no price: keep"]) end
    -- the lowest competitor, by A3's own filter
    local low, short, white = nil, (num(o.ignoreShort) or 0) * 3600, ctx.white or {}
    for _, l in ipairs(list or {}) do
        local u = num(l.unit)
        local ours = l.mine or (type(l.seller) == "string" and white[l.seller:lower()])
        if u and not ours and not (short > 0 and l.left and l.left < short) and not (o.belowMin == "ignore" and u < v.min) then
            low = low and math.min(low, u) or u
        end
    end
    local kp = num(o.keepPosted) or 0
    local function go(why, text, gain)
        if kp > 0 and (num(ctx.count) or 1) <= kp then return cv("keep", "keep posted", string.format(L["keep: the last %d stay posted"], kp)) end
        return cv("cancel", why, text, gain)
    end
    if low and low < unit then
        if not o.cancelUndercut then return cv("keep", "off", L["undercut: cancel undercut is off"]) end
        if not res.post then return cv("keep", "below min", L["undercut, below min: keep"]) end
        if res.price >= unit then return cv("keep", "min", unit <= v.min and L["undercut, at min: keep"] or L["undercut, same price again: keep"]) end
        return go("undercut", L["cancel: undercut"])
    end
    local th = num(ctx.threshold)
    if o.cancelHigher and th and res.post and res.price - unit >= th then
        return go("higher", L["cancel: repost higher"], res.price - unit)
    end
    return cv("keep", "fair", L["not undercut: keep"])
end

-- the scan: A.cancel = {queue = {id}, lists = {[id] = {list, commodity}}, inflight, retried, sent = {[auctionID] = true}, sends, at}
-- One SendSellSearchQuery per owned item with an auction operation, one in flight, each when the throttle is ready.
function A.CancelTargets()
    local G, seen, out = ns.Groups, {}, {}
    if not (G and G.ItemOp) then return out end
    for _, a in ipairs(A.Owned()) do
        if not seen[a.id] and G.ItemOp(a.id, "auction") then seen[a.id] = true; out[#out + 1] = a.id end
    end
    table.sort(out)
    return out
end
-- -> the number of items to search, or nil and why
function A.CancelScanStart()
    local S = ns.Sell
    if not (ns.AH and ns.AH.open) then return nil, L["Open the auction house first"] end
    if S and S.scan and (S.scan.inflight or (S.scan.queue and S.scan.queue[1])) then return nil, L["The post scan is running"] end
    local ids = A.CancelTargets()
    local n = #ids
    A.cancel = { queue = ids, lists = {}, retried = {}, sent = {}, sends = 0, at = now() }
    A.CancelPump()
    return n
end
function A.CancelPump()
    local sc, C = A.cancel, _G.C_AuctionHouse
    if not (sc and not sc.inflight and sc.queue[1] and ns.AH and ns.AH.open) then return end
    if not (type(C) == "table" and C.SendSellSearchQuery and C.MakeItemKey) then return end
    if C.IsThrottledMessageSystemReady and pc(C.IsThrottledMessageSystemReady) == false then return end
    local id = table.remove(sc.queue, 1)
    sc.inflight = id
    if not pcall(C.SendSellSearchQuery, pc(C.MakeItemKey, id), { { sortOrder = 0, reverseSort = false } }, true) then
        sc.inflight = nil; return A.CancelPump() -- the search errored: skip the item, never stall the scan
    end
    local T, n = _G.C_Timer, sc.sends + 1
    sc.sends = n
    if type(T) == "table" and T.After then T.After(10, function() -- no answer in 10 s counts as a drop
        if A.cancel ~= sc or sc.inflight ~= id or sc.sends ~= n then return end
        A.OnCancelScanEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
    end) end
end
function A.OnCancelScanEvent(e, a)
    local sc = A.cancel
    if not sc then return end
    if e == "AUCTION_CANCELED" then sc.sent[num(a) or a] = nil; return end
    if e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then return A.CancelPump() end
    if e == "AUCTION_HOUSE_CLOSED" then A.cancel = nil; return end -- the next visit scans again
    if e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        local id = sc.inflight
        sc.inflight = nil
        if id and not sc.retried[id] then sc.retried[id] = true; table.insert(sc.queue, 1, id) end
        return A.CancelPump()
    end
    local commodity = e == "COMMODITY_SEARCH_RESULTS_UPDATED"
    if not commodity and e ~= "ITEM_SEARCH_RESULTS_UPDATED" then return end
    local id = commodity and num(a) or (type(a) == "table" and num(a.itemID))
    if not id or id ~= sc.inflight then return end -- someone else's search
    sc.inflight = nil
    local S = ns.Sell
    sc.lists[id] = { list = S and S.ReadListings and S.ReadListings(id, commodity) or {}, commodity = commodity, at = now() }
    A.CancelPump()
end
A.LIST_TTL = 300 -- a stored search older than this is not trusted
-- the verdict rows from the stored searches and our auctions now (live: a cancelled auction is gone, one sent waits for its event)
-- -> rows {ref, id, unit, qty, verdict, cost} (cancel first: undercut, then higher, dearest first), the number to cancel
function A.CancelRows()
    local sc, G, S = A.cancel, ns.Groups, ns.Sell
    if not (sc and G) then return {}, 0 end
    local owned, count, live = A.Owned(), {}, {}
    for _, a in ipairs(owned) do
        live[a.ref] = true
        if not sc.sent[a.ref] then count[a.id] = (count[a.id] or 0) + 1 end
    end
    for ref in pairs(sc.sent) do if not live[ref] then sc.sent[ref] = nil end end
    local key = S and S.AHKey and S.AHKey() or (ns.AH and ns.AH.openKey)
    local C = _G.C_AuctionHouse
    local step = type(C) == "table" and C.SupportsCopperValues and pc(C.SupportsCopperValues) == false and 100 or 1
    table.sort(owned, function(x, y) if x.unit ~= y.unit then return x.unit > y.unit end return (num(x.ref) or 0) < (num(y.ref) or 0) end)
    local rows, n, cache = {}, 0, {}
    for _, a in ipairs(owned) do
        local got = sc.lists[a.id]
        if got and now() - (num(got.at) or 0) > A.LIST_TTL then got = nil end
        if got and not sc.sent[a.ref] then
            local o, opName = G.ItemOp(a.id, "auction")
            local c = cache[a.id]
            if not c then
                c = { v = {} }
                for _, k in ipairs({ "min", "normal", "max", "undercut" }) do c.v[k] = (G.Price(a.id, "auction", k, key)) end
                local PS = ns.PriceString
                if o and PS and PS.Value and PS.Check and PS.Check(o.repost) then c.th = PS.Value(o.repost, a.id, key) end
                c.white = S and S.Whitelist and S.Whitelist(o and o.whitelist) or {}
                c.ok = o and G.OpValid("auction", opName)
                cache[a.id] = c
            end
            local x = c.ok and A.CancelVerdict(o, c.v, got.list, { step = step, white = c.white, count = count[a.id], threshold = c.th, commodity = got.commodity }, { unit = a.unit, bid = a.bid })
                or cv("keep", "price string", L["price string invalid"])
            if x.act == "cancel" then n = n + 1; count[a.id] = (count[a.id] or 1) - 1 end
            rows[#rows + 1] = { ref = a.ref, id = a.id, unit = a.unit, qty = a.qty, verdict = x }
        end
    end
    local order = { undercut = 1, higher = 2 }
    local seq = {}
    for i, r in ipairs(rows) do seq[r] = i end
    table.sort(rows, function(x, y)
        local a, b = x.verdict.act == "cancel" and (order[x.verdict.why] or 3) or 9, y.verdict.act == "cancel" and (order[y.verdict.why] or 3) or 9
        if a ~= b then return a < b end
        return seq[x] < seq[y]
    end)
    if type(C) == "table" and C.GetCancelCost then
        for _, r in ipairs(rows) do if r.verdict.act == "cancel" then r.cost = num(pc(C.GetCancelCost, r.ref)) end end
    end
    return rows, n
end
-- the verdict of one auction of ours (My Auctions' column) -> {act, why, text, cost} | nil (not scanned)
function A.CancelVerdictOf(ref)
    for _, r in ipairs((A.CancelRows())) do
        if r.ref == ref then
            local x = r.verdict
            return { act = x.act, why = x.why, text = x.text, cost = r.cost }
        end
    end
end
-- one click or key press, one CancelAuction (never a loop): the top row that CanCancelAuction allows. -> its auctionID | nil
function A.CancelScanNext()
    if pc(_G.InCombatLockdown) then return nil end
    local C = _G.C_AuctionHouse
    if not (type(C) == "table" and C.CancelAuction and C.CanCancelAuction) then print(L["TorporSim: this client cannot cancel from the addon: use the auction house's Auctions tab"]); return nil end
    if not (ns.AH and ns.AH.open) then return nil end
    if not A.cancel then print(L["TorporSim: run a Cancel scan first"]); return nil end
    for _, r in ipairs((A.CancelRows())) do
        if r.verdict.act == "cancel" and pc(C.CanCancelAuction, r.ref) then
            A.cancel.sent[r.ref] = true
            pc(C.CancelAuction, r.ref)
            print(string.format(L["TorporSim: cancelled one auction (%s), %s"], M() and M().NameOf(r.id) or r.id, r.cost and r.cost > 0 and string.format(L["fee %s"], coinT(r.cost)) or L["no fee"]))
            return r.ref
        end
    end
    print(L["TorporSim: nothing to cancel"])
end
_G.TorporSim_CancelNext = function() pcall(A.CancelScanNext) end
_G.BINDING_NAME_TORPORSIM_CANCEL_NEXT = L["Cancel next auction (My Auctions)"]

-- the loop: cancelled items come back by mail (collect at the mailbox), then the post scan tags them "reposting" for 2 hours
A.REPOST_SEC = 7200
function A.CancelledMailCount(letters)
    local n = 0
    for _, m in ipairs(letters or {}) do if m.kind == "ah_cancelled" and not m.read then n = n + 1 end end
    return n
end
function A.CancelledMailText(n) n = num(n) or 0; if n > 0 then return string.format(L["%d cancelled items waiting in mail"], n) end end
-- the count seen at the last mailbox visit (one number, not a list)
function A.Me() local Lg = ns.Ledger; return Lg and Lg.Me and Lg.Me() or nil end
function A.CancelledMailNow() local m = db().cancelMail; return type(m) == "table" and m.c == A.Me() and num(m.n) or 0 end
function A.Reposting(id)
    local Lg = ns.Ledger
    if not (Lg and Lg.DB and Lg.Me) then return false end
    local me, t = Lg.Me(), now()
    local cancels = Lg.DB().cancels or {}
    for i = #cancels, 1, -1 do
        local x = cancels[i]
        if type(x) ~= "table" or (num(x.t) or 0) < t - A.REPOST_SEC then break end
        if x.id == id and x.c == me then return true end
    end
    return false
end

-- John (F300): scan, read verdicts as counts and ids only; cancelling is a prepared button the player clicks
function A.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or A.toolsOn then return end
    A.toolsOn = true
    TL.Register("cancelscan.start", { kind = "action", desc = "Start a cancel scan at the open auction house: one search per auction item that has an auction operation",
        returns = "{ items } | { err }",
        run = function()
            local n, why = A.CancelScanStart()
            if not n then return { err = why } end
            return { items = n }
        end })
    TL.Register("cancelscan.rows", { kind = "read", desc = "The cancel scan's verdict per auction: item id, cancel or keep, why (no prices)",
        returns = "{ { id, act, why } }",
        run = function()
            local out = {}
            for _, r in ipairs((A.CancelRows())) do out[#out + 1] = { id = r.id, act = r.verdict.act, why = r.verdict.why } end
            return out
        end })
    TL.Register("cancelscan.waiting_back", { kind = "read", desc = "How many cancelled-auction letters waited in the mailbox at the last visit",
        returns = "{ n }", run = function() return { n = A.CancelledMailNow() } end })
    TL.Register("cancelscan.cancel_next", { kind = "prepare", desc = "A button that cancels the next auction the cancel scan marked (one click, one cancel)",
        run = function() return { label = L["Cancel next auction"], click = A.CancelScanNext } end })
end

function A.SetFloor(id, copper) local d = db(); d.post = d.post or {}; d.post[id] = d.post[id] or {}; d.post[id].floor = num(copper) end

---------------------------------------------------------------- sniper-lite and shopping
-- the AH's browse results (C_AuctionHouse.GetBrowseResults: our Browse page's or the game's last search) under pct % of the 30-day
-- median: -> {{id, name, unit, pct}} best first (the player clicks and buys). Forever has no legacy GetAuctionItemInfo list.
function A.Deals(pct)
    local out, m, C = {}, M(), _G.C_AuctionHouse
    if not (m and type(C) == "table" and C.GetBrowseResults) then return out end
    local rows = pc(C.GetBrowseResults)
    for i = 1, math.min(type(rows) == "table" and #rows or 0, 500) do
        local r = rows[i]
        local id = type(r) == "table" and type(r.itemKey) == "table" and num(r.itemKey.itemID)
        local st = id and m.Stats(m.Series(id))
        local unit = id and num(r.minPrice)
        if unit and st and A.IsDeal(unit, st.ma30, pct) then out[#out + 1] = { id = id, name = m.NameOf and m.NameOf(id) or id, unit = unit, pct = math.floor(unit / st.ma30 * 100) } end
    end
    table.sort(out, function(a, b) return a.pct < b.pct end)
    return out
end
-- shopping list: the craft queue's lines, then missing mats found by Craft.lua; names only
function A.ShopList()
    local out, seen = {}, {}
    local function add(n) if type(n) == "string" and n ~= "" and not seen[n] then seen[n] = true; out[#out + 1] = n end end
    for _, l in ipairs(ns.Queue and ns.Queue.Items and ns.Queue.Items() or {}) do add(l.name) end
    for _, n in ipairs(ns.Craft and ns.Craft.Missing and ns.Craft.Missing() or {}) do add(n) end
    return out
end
local shopAt = 0
function A.ShopNext()
    local list = A.ShopList()
    if #list == 0 then return print(L["TorporSim: the shopping list is empty (craft queue, missing mats)"]) end
    shopAt = shopAt % #list + 1
    local name = list[shopAt]
    -- our Browse page (throttled C_AuctionHouse browse, results in our list); else a plain browse query. Never Blizzard's search
    -- bar (F401: it is hidden under the AH takeover)
    local Br, U = ns.Browse, ns.UI
    local C = _G.C_AuctionHouse
    if Br and Br.Search then pc(Br.Search, { text = name }); if U and U.Open then pc(U.Open, "browse") end
    elseif type(C) == "table" and C.SendBrowseQuery then pc(C.SendBrowseQuery, { searchString = name, sorts = {}, filters = {} }) end
    print(string.format("TorporSim: %d/%d %s", shopAt, #list, name))
end

---------------------------------------------------------------- watch list (F200, spec naowh-market-watch): a target price per item
-- and auction house; each scan says once in chat when the lowest is at or under it. w = {[id] = {p = target, told = last told}}.
A.WATCH_MAX = 100
-- p nil: stop watching. -> false when the list is full (an existing item can always change)
function A.WatchSet(w, id, p)
    id, p = num(id), num(p)
    if not id then return false end
    if not p then w[id] = nil; return true end
    if not w[id] then
        local n = 0
        for _ in pairs(w) do n = n + 1 end
        if n >= A.WATCH_MAX then return false end
    end
    w[id] = { p = math.floor(p), told = w[id] and w[id].p == math.floor(p) and w[id].told or nil }
    return true
end
-- lowestById: this house's lowest now. Once per price: again only at a lower price, or after it went back over the target.
-- -> {{id, price, target}}
function A.WatchCheck(w, lowestById)
    local out = {}
    for id, e in pairs(w) do
        local low = num(lowestById[id])
        if low and low <= e.p then
            if not e.told or low < e.told then e.told = low; out[#out + 1] = { id = id, price = low, target = e.p } end
        elseif low then e.told = nil end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end
function A.WatchUnder(w, lowestById)
    local n = 0
    for id, e in pairs(w) do local low = num(lowestById[id]); if low and low <= e.p then n = n + 1 end end
    return n
end
-- this auction house's list (TorporSimDB.watch[key]); key nil: the open AH, else the player's faction
function A.Watch(key)
    local d, H = db(), ns.AH
    key = key or (H and (H.open and H.openKey or (H.Mine and pc(H.Mine)))) or "Alliance"
    d.watch = type(d.watch) == "table" and d.watch or {}
    d.watch[key] = type(d.watch[key]) == "table" and d.watch[key] or {}
    return d.watch[key], key
end
local function lowestOf(key, w) -- only the watched items' lowest (a scan holds thousands)
    local low, st = {}, ns.AH and ns.AH.Latest and pc(ns.AH.Latest, key)
    local items = type(st) == "table" and type(st.items) == "table" and st.items or {}
    for id in pairs(w) do local e = items[id]; low[id] = type(e) == "table" and num(e.min) or nil end
    return low
end
function A.WatchCount(key) local w, k = A.Watch(key); return A.WatchUnder(w, lowestOf(k, w)) end
-- the Watch button (Market detail): a target typed in a popup (prefilled with the lowest now); watching already: stop
function A.WatchPrompt(id, suggest, done)
    local w = A.Watch()
    if w[id] then A.WatchSet(w, id, nil); if done then done() end return end
    local D, m = _G.StaticPopupDialogs, M()
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return end
    local function set(t)
        local S = ns.Shop
        local c = S and S.ParseCoin and S.ParseCoin(t)
        if not c or c <= 0 then return print(L["TorporSim: type a price like 1g 20s"]) end
        if not A.WatchSet(A.Watch(), id, c) then return print(string.format(L["TorporSim: the watch list is full (%d items)"], A.WATCH_MAX)) end
        print(string.format(L["TorporSim: watching %s at %s or less"], m and m.NameOf(id) or id, m and m.Coin(c) or c))
        if done then done() end
    end
    D.TORPORSIM_WATCH = { text = L["Watch %s: say in chat after a scan when it is at or under this price"], button1 = _G.OKAY or L["OK"], button2 = _G.CANCEL or L["Cancel"],
        hasEditBox = true, maxLetters = 20, timeout = 0, hideOnEscape = true, whileDead = true, preferredIndex = 3,
        OnShow = function(self) local eb = self.editBox or (self.GetEditBox and self:GetEditBox()); if eb and suggest and m then eb:SetText(m.Plain(m.Coin(suggest))) end end,
        OnAccept = function(self) local eb = self.editBox or (self.GetEditBox and self:GetEditBox()); if eb then set(eb:GetText()) end end,
        EditBoxOnEnterPressed = function(self) local p = self:GetParent(); set(self:GetText()); if p and p.Hide then p:Hide() end end }
    pcall(_G.StaticPopup_Show, "TORPORSIM_WATCH", m and m.NameOf(id) or tostring(id))
end
-- after a scan (ns.Fire "MARKET"): one chat line per item that came at or under its target
function A.OnScan()
    local w, key = A.Watch()
    for _, x in ipairs(A.WatchCheck(w, lowestOf(key, w))) do
        local m = M()
        print(string.format(L["TorporSim watch: %s is %s (your target %s)"], m and m.NameOf(x.id) or x.id, m and m.Coin(x.price) or x.price, m and m.Coin(x.target) or x.target))
    end
end
if ns.On then ns.On("MARKET", function() pcall(A.OnScan) end) end

---------------------------------------------------------------- the game's post-warning popup (F307, spec tsm-ah-forever-api 3.4)
-- A post that needs confirming fires AUCTION_HOUSE_POST_WARNING; Blizzard's frame (alive under our takeover) shows its global popup,
-- whose Accept confirms only Blizzard's own sell frame. A post-hook on that Accept confirms ours inside the same click; Cancel or
-- AUCTION_HOUSE_POST_ERROR drops it. ponytail: a pending post older than 60 s is dropped, so a later post from the game's own Sell tab
-- is never confirmed as ours.
A.POPUP = "AUCTION_HOUSE_POST_WARNING"
local pending
-- one post (price: unit copper for a commodity, the buyout for an item); armed for the popup only when the game says it needs
-- confirming, so a failed or straight-through post is never confirmed by a later Accept
function A.PostNow(commodity, loc, dur, qty, price, bid)
    local C = _G.C_AuctionHouse
    local needs
    if commodity then needs = pc(C.PostCommodity, loc, dur, qty, price) else needs = pc(C.PostItem, loc, dur, qty, bid, price) end
    pending = needs == true and { c = commodity, loc = loc, dur = dur, qty = qty, price = price, bid = bid, at = now() } or nil
end
function A.ConfirmPending()
    local p, C = pending, _G.C_AuctionHouse
    pending = nil
    if not (p and type(C) == "table") or now() - p.at > 60 then return false end
    if p.c then return pcall(C.ConfirmPostCommodity, p.loc, p.dur, p.qty, p.price) and true or false end
    return pcall(C.ConfirmPostItem, p.loc, p.dur, p.qty, p.bid, p.price) and true or false
end
function A.DropPending() pending = nil end
local hooked
function A.HookPostWarning()
    local d = type(_G.StaticPopupDialogs) == "table" and _G.StaticPopupDialogs[A.POPUP]
    if hooked == d or type(d) ~= "table" or type(_G.hooksecurefunc) ~= "function" then return end
    hooked = d
    if type(d.OnAccept) == "function" then _G.hooksecurefunc(d, "OnAccept", function() pcall(A.ConfirmPending) end) end
    if type(d.OnCancel) == "function" then _G.hooksecurefunc(d, "OnCancel", A.DropPending) end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MAIL_INBOX_UPDATE", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_AUCTION_CREATED",
        "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_CANCELED", "PLAYER_LOGIN" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, e, a) pcall(function()
        if e == "COMMODITY_SEARCH_RESULTS_UPDATED" or e == "ITEM_SEARCH_RESULTS_UPDATED" or e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY"
            or e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" or e == "AUCTION_CANCELED" then
            if A.cancel then
                A.OnCancelScanEvent(e, a)
                local pg = ns.Sell and ns.Sell.page
                if pg and pg.mine and pg.mine.IsShown and pg.mine:IsShown() then pcall(pg.mine.Paint) end
            end
            return
        end
        if e == "PLAYER_LOGIN" then A.RegisterTools(); return end -- Tools.lua loads after this file
        if e == "AUCTION_HOUSE_CLOSED" then A.OnCancelScanEvent(e) end
        if e == "MAIL_INBOX_UPDATE" then A.ScanMail()
        elseif e == "AUCTION_HOUSE_SHOW" then A.HookPostWarning()
        else A.DropPending() end -- closed, failed or created: nothing left to confirm
    end) end)
end
