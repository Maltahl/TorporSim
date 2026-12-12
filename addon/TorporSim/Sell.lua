-- TorporSim: Market tab > "Sell" (owner 2026-12-09): a quick scan of what the character carries with what it would fetch.
-- Rows: bags (and the bank as last seen, marked "in bank"); per item qty @ price = total, the net after the AH cut and the deposit,
-- auction house or vendor, the trend against the normal price. Price: PriceRule.Suggest (the addon's one posting rule).
-- Left out: soulbound, quest items, the hearthstone. Kept: your own class's reagents, your plan's wanted/BiS items, items you
-- marked Keep. Not for now: vendor food and drink, items you removed (x). "John says wait": the lowest now is more than
-- waitPct % under the average. Posting (AH open): one hardware click per post through AuctionTools.SellAll; List Next posts
-- the next ready row; never in combat. Works with the AH closed as an estimate (last scans, TSM, estimated deposit).
-- Pure rules tested in tests/sell_test.lua with a fake client.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local S = {}
ns.Sell = S

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max, min = math.floor, math.max, math.min
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    c.sell = type(c.sell) == "table" and c.sell or {}
    local s = c.sell
    s.keep = type(s.keep) == "table" and s.keep or {}
    s.skip = type(s.skip) == "table" and s.skip or {}
    return s
end

---------------------------------------------------------------- bulk buy past one stack (F269)
-- The merchant "how many" buy: N items in whole bundles, each BuyMerchantItem call at most the merchant's max stack (a bundled item
-- is one call per bundle: the quantity argument differs between clients for bundles, 1 never over-buys). Capped by gold, bag room
-- and vendor stock. One hardware click runs one plan, at most BULK_CALLS calls; never in combat; extended-cost items keep the game's popup.
S.BULK_CALLS = 40
-- o = {want, bundle, maxStack, price (per bundle), money, room (items that fit), avail (-1 = unlimited), ext}
-- -> {calls = {qty...}, items, cost, cap = "gold" | "room" | "stock" | "calls" | nil}
function S.BulkPlan(o)
    local out = { calls = {}, items = 0, cost = 0 }
    o = type(o) == "table" and o or {}
    local want, bundle = floor(num(o.want) or 0), max(1, floor(num(o.bundle) or 1))
    local ms, price = max(1, floor(num(o.maxStack) or 1)), num(o.price) or 0
    if o.ext or want < 1 then return out end
    local n, cap = floor(want / bundle), nil -- bundles
    local function lim(v, why) if v < n then n, cap = max(0, v), why end end
    if price > 0 then lim(floor((num(o.money) or 0) / price), "gold") end
    lim(floor((num(o.room) or 0) / bundle), "room")
    local av = num(o.avail); if av and av >= 0 then lim(floor(av / bundle), "stock") end
    if bundle > 1 then
        if n > S.BULK_CALLS then n, cap = S.BULK_CALLS, "calls" end
        for i = 1, n do out.calls[i] = 1 end
    else
        local left = n
        while left > 0 and #out.calls < S.BULK_CALLS do local q = min(left, ms); out.calls[#out.calls + 1] = q; left = left - q end
        if left > 0 then n, cap = n - left, "calls" end
    end
    out.items, out.cost, out.cap = n * bundle, n * price, cap
    return out
end
-- how many of the item fit: free bag slots x stack size (plain bags; a conservative count)
function S.BagRoom(id)
    local free = 0
    for bag = 0, 4 do
        local c = _G.C_Container
        local n = type(c) == "table" and pc(c.GetContainerNumFreeSlots, bag) or pc(_G.GetContainerNumFreeSlots, bag)
        free = free + (num(n) or 0)
    end
    local CP = ns.Compat
    local st = CP and CP.ItemInfo and select(8, CP.ItemInfo(id)) or nil
    return free * max(1, num(st) or 1)
end
-- the click: buy up to `want` items of merchant row `index`. o.room overrides the bag count. -> copper planned | false, why
function S.BulkBuy(index, want, o)
    o = o or {}
    local ic = _G.InCombatLockdown
    if type(_G.BuyMerchantItem) ~= "function" then return false, "no merchant" end
    if type(ic) == "function" and ic() then return false, "combat" end
    if not S.MerchantOpen() and not o.room then return false, "no merchant" end
    local CP = ns.Compat
    local _, _, price, bundle, avail, _, _, ext = CP.MerchantItemInfo(index)
    if not price then return false, "no item" end
    local id = num(pc(_G.GetMerchantItemID, index))
    local plan = S.BulkPlan({ want = want, bundle = num(bundle), maxStack = num(pc(_G.GetMerchantItemMaxStack, index)) or 1, price = price,
        money = num(pc(_G.GetMoney)) or 0, room = o.room or (id and S.BagRoom(id)) or 0, avail = avail, ext = ext })
    if #plan.calls == 0 then return false, ext and "extended cost" or (plan.cap or "nothing") end
    for _, q in ipairs(plan.calls) do pcall(_G.BuyMerchantItem, index, q) end
    return plan.cost
end

---------------------------------------------------------------- data
S.HEARTH = { [6948] = true }
-- spell reagents per class (item ids). ponytail: a fixed list, no spell-reagent data in the client or the guild pack; add ids here
S.CLASS_REAGENTS = {
    shaman = { 17030, 17057, 17058 },                                      -- Ankh, Shiny Fish Scales, Fish Oil
    paladin = { 17033, 21177 },                                             -- Symbol of Divinity, Symbol of Kings
    priest = { 17028, 17029, 17056 },                                       -- Holy Candle, Sacred Candle, Light Feather
    mage = { 17031, 17032, 17020, 17056 },                                  -- Rune of Teleportation / Portals, Arcane Powder, Light Feather
    druid = { 17021, 17026, 17034, 17035, 17036, 17037, 17038, 22147, 22148 }, -- Wild Berries, Wild Thornroot, the seeds, Quillvine
    rogue = { 5140, 5530 },                                                 -- Flash Powder, Blinding Powder
    warlock = { 6265, 5565, 16583 },                                        -- Soul Shard, Infernal Stone, Demonic Figurine
    hunter = {}, warrior = {},
}
-- innkeeper / vendor food and drink (ids), besides anything food-or-drink a merchant was seen selling (TorporSimDB.vendorSeen)
S.VENDOR_FOOD = {}
for _, id in ipairs({ 159, 1179, 1205, 1708, 1645, 8766, -- water, milk, juices, Moonberry Juice, Morning Glory Dew
    4540, 4541, 4542, 4544, 4601, 8950, -- breads
    414, 422, 1707, 2070, 3927, 8932, -- cheese
    117, 2287, 3770, 3771, 4599, 8952, -- meat
    4536, 4537, 4538, 4539, 4602, 8953, -- fruit
    4604, 4605, 4606, 4607, 4608, 8948, -- mushrooms
    787, 4592, 4593, 4594, 8957, 21552 }) do S.VENDOR_FOOD[id] = true end -- fish

---------------------------------------------------------------- rules (pure)
-- it = {id, name, bound, quest, food (consumable food & drink)}; ctx = {class, keep, skip, vendorSeen, wanted(id)}.
-- -> "hide" | "kept" | "notnow" | nil (for sale), and why
function S.Classify(it, ctx)
    ctx = ctx or {}
    local id = it.id
    if S.HEARTH[id] then return "hide", L["Hearthstone"] end
    if it.bound then return "hide", L["Soulbound"] end
    if it.quest then return "hide", L["Quest item"] end
    local set = ns.GearSets and ns.GearSets.SetOf(id) -- F247: gear-set pieces (off-spec, backup sets too) are always kept, no off switch
    if set then return "kept", string.format(L["In gear set %s"], set) end
    if (ctx.keep or {})[id] then return "kept", L["Keep"] end
    for _, r in ipairs(S.CLASS_REAGENTS[ctx.class or ""] or {}) do if r == id then return "kept", L["Class reagent"] end end
    if ctx.wanted and ctx.wanted(id) then return "kept", L["On your plan"] end
    if (ctx.skip or {})[id] then return "notnow", L["Removed"] end
    if S.VENDOR_FOOD[id] or (it.food and (ctx.vendorSeen or {})[id]) or tostring(it.name or ""):find("^Conjured ") then return "notnow", L["Vendor food"] end
end

-- deposit estimate (AH closed): vendor price x qty x 15% per 2 h on a faction AH, 75% at Blackwater (the server's 5% / 25% x 3).
-- dur 1/2/3 = 2/8/24 h on Forever (spec naowh-market-small S3; not retail's 12/24/48)
S.DUR_HOURS = { 2, 8, 24 }
function S.EstDeposit(vendor, qty, dur, key)
    return floor((num(vendor) or 0) * (num(qty) or 1) * ({ 1, 2, 4 })[dur or 2] * (key == "Neutral" and 0.75 or 0.15))
end

-- the money of one row from r.qty, r.price, r.depUnit, r.vendor, r.cut -> fills gross/cutC/deposit/net/vendorTotal/vendorBetter/value
function S.Calc(r)
    local q = max(0, floor(num(r.qty) or 0))
    r.vendorTotal = (num(r.vendor) or 0) * q
    if r.price then
        r.gross = r.price * q
        r.cutC = floor(r.gross * (r.cut or 0.05))
        r.deposit = floor((num(r.depUnit) or 0) * q + 0.5)
        r.net = r.gross - r.cutC - r.deposit
    else r.gross, r.cutC, r.deposit, r.net = nil, nil, 0, nil end
    -- the deposit comes back with a sale: vendor vs what the sale pays after the cut
    r.vendorBetter = r.vendorTotal > 0 and (not r.net or r.vendorTotal > r.gross - r.cutC) or false
    r.value = r.vendorBetter and r.vendorTotal or (r.net or 0)
    return r
end

-- one row: it = {id, qty, vendor, bank}; s = PriceRule's {price, avg, lowest, mv, why}; o = {cut, depUnit, waitPct, price (typed)}
function S.Row(it, s, o)
    s, o = s or {}, o or {}
    local r = { id = it.id, qty = it.qty, vendor = it.vendor, bank = it.bank, cut = o.cut or 0.05, depUnit = o.depUnit,
        avg = s.avg, lowest = s.lowest, mv = s.mv, why = s.why, sug = s.price, price = num(o.price) or s.price, s = s }
    local normal = s.avg or s.mv
    if s.lowest and normal and normal > 0 then r.trend = (s.lowest - normal) / normal end
    r.wait = (s.why ~= "my" and s.lowest and normal and s.lowest < normal * (1 - (o.waitPct or 15) / 100)) and true or false
    r.state = r.wait and "waiting" or "ready"
    return S.Calc(r)
end

-- items the vendor pays more for (owner 2026-12-09): -> count, vendor total
function S.VendorThese(rows)
    local n, t = 0, 0
    for _, r in ipairs(rows or {}) do if not r.kind and not r.bank and r.vendorBetter and not r.done then n, t = n + 1, t + (r.vendorTotal or 0) end end
    return n, t
end
-- the red warning of a vendor-better row, per one: "Vendor pays 2s 18c, the AH gives you 1s 90c after the cut. Vendor it."
function S.VendorWarn(r, coin)
    local q = max(1, num(r.qty) or 1)
    if not (r.vendorBetter and r.net) then return nil end
    return string.format(L["Vendor pays %s, the AH gives you %s after the cut. Vendor it."], coin(r.vendor), coin(max(0, floor((r.gross - r.cutC) / q))))
end
-- a merchant window is open: vendoring is one click on the row (the game's own right-click sale)
function S.MerchantOpen() local m = _G.MerchantFrame; return m and m.IsShown and pc(m.IsShown, m) and true or false end
-- sells one stack of id to the open merchant (hardware click from the row) -> true when a stack went
function S.VendorOne(id)
    if not S.MerchantOpen() then return false end
    local C, b, sl = _G.C_Container, ns.FindInBags(id)
    if not b then return false end
    S.Own(pc, C and C.UseContainerItem or _G.UseContainerItem, b, sl) -- a sale John prepared: not a choice to learn from
    return true
end

-- "List below vendor price anyway?" (StaticPopup) -> go() on Yes; true when it asked
function S.ConfirmPost(r, go)
    local D = _G.StaticPopupDialogs
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return false end
    D.TORPORSIM_SELL_BELOW_VENDOR = { text = L["List below vendor price anyway?"] .. "\n%s", button1 = _G.YES or L["Yes"], button2 = _G.NO or L["No"],
        OnAccept = function() go() end, timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3 }
    _G.StaticPopup_Show("TORPORSIM_SELL_BELOW_VENDOR", S.VendorWarn(r, function(c) local M = ns.Market; return M and M.Coin(c) or tostring(c) end) or "")
    return true
end
-- under the item's group min (Groups.lua, F376/F288): "Post under your min price?" -> go() on Yes; once per typed price. true when it asked
function S.AskMin(r, go)
    local G = ns.Groups
    if r.minOk == r.price or not (G and G.Confirm) then return false end
    return G.Confirm(r.id, r.price, S.AHKey(), function() r.minOk = r.price; go() end)
end
---------------------------------------------------------------- plan to sell (owner 2026-12-09: "so I don't forget"): Transfer.lua jobs of kind "sell"
function S.Planned() local X = ns.Transfer; return X and X.SellJobs(X.DB(), X.Me()) or {} end
function S.TogglePlan(r)
    local X = ns.Transfer
    if not X then return false end
    if r.planned then X.DropSell(X.DB(), X.Me(), r.id); r.planned = nil; return false end
    X.PlanSell(X.DB(), { item = r.id, qty = r.qty, from = X.Me(), name = r.name, value = r.value, at = num(pc(_G.time)) })
    r.planned = true
    return true
end
-- the guild site's Plan to sell (MyLists.lua, owner 2026-12-09): the account's open sell jobs, one per item (any character).
-- view -> {[id] = {q = qty, c = character key}}; apply("set", id, {q, c}) (a new one on c, or this character) / apply("del", id) -> true
function S.SyncView()
    local X, v = ns.Transfer, {}
    if not X then return v end
    for _, j in ipairs(X.DB()) do if j.kind == "sell" and j.state == "open" and num(j.item) and not v[j.item] and (num(j.qty) or 0) >= 1 then v[j.item] = { q = math.min(floor(num(j.qty)), 10000), c = j.from } end end -- the first open job, the one SyncApply sets
    return v
end
function S.SyncApply(op, id, e)
    local X = ns.Transfer
    if not X then return false end
    local jobs = X.DB()
    if op == "del" then
        for i = #jobs, 1, -1 do local j = jobs[i]; if j.kind == "sell" and j.item == id then table.remove(jobs, i) end end
        return true
    end
    for _, j in ipairs(jobs) do if j.kind == "sell" and j.state == "open" and j.item == id then j.qty = e.q; return true end end
    -- the site names the character "First Surname": the account's character of that first name (TorporSimDB.chars "Name-Realm"), else this one
    -- (an exact key first, then that name on this realm, then on any realm)
    local chars = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}
    local from, first, me = nil, type(e.c) == "string" and e.c:match("^([^%s%-]+)"), X.Me()
    if first then
        if chars[e.c] then from = e.c
        elseif chars[first .. "-" .. (me:match("%-(.+)$") or "")] then from = first .. "-" .. me:match("%-(.+)$")
        else for k, ch in pairs(chars) do if (type(ch) == "table" and ch.name == first) or tostring(k):match("^([^%-]+)") == first then from = k; break end end end
    end
    local M = ns.Market
    return X.PlanSell(jobs, { item = id, qty = e.q, from = from or X.Me(), name = M and M.NameOf and pc(M.NameOf, id) or nil, at = num(pc(_G.time)) }) ~= nil
end
-- listed (or sold): the plan is done
function S.PlanDone(id) local X = ns.Transfer; if X then X.DropSell(X.DB(), X.Me(), id) end end
-- the bank prompt text: "John: take out 7 items to sell (~4g 88s)" and the progress "3 / 7"; nil when nothing is planned
function S.BankPromptText(p, coinF)
    if not p or p.total == 0 then return nil end
    local t = p.n > 0 and string.format(L["John: take out %d items to sell"], p.n) .. (p.value > 0 and (" (~" .. coinF(p.value) .. ")") or "")
        or L["John: all planned items are in your bags. List them at the auction house."]
    return t, string.format("%d / %d", p.done, p.total)
end
-- planned items in the bags when the AH opens -> the toast line, nil without any
function S.AHReminderText(rows)
    local n = 0
    for _, r in ipairs(rows or {}) do if r.planned and not r.bank and not r.done then n = n + 1 end end
    return n > 0 and string.format(L["John: %d planned items ready to list - List Next"], n) or nil, n
end

-- "John says wait · usually 2s 80c, now 2s 34c"
function S.WaitText(r, coin) return string.format(L["John says wait · usually %s, now %s"], coin(r.avg or r.mv), coin(r.lowest)) end

-- rows List Next may post: ready (not kept / removed / vendor-better / in the bank / done / in flight), waiting ones only when
-- they are shown and set to Sell anyway
function S.Listable(r, showWaiting)
    if r.skipped or r.held or r.bank or not r.price or r.done or r.pending or (num(r.qty) or 0) <= 0 or r.kind then return false end
    if r.state == "waiting" then return (showWaiting and r.anyway) and true or false end
    return not r.vendorBetter
end
function S.Next(rows, showWaiting) -- planned sales first (taken out of the bank for this)
    for _, r in ipairs(rows) do if r.planned and S.Listable(r, showWaiting) then return r end end
    for _, r in ipairs(rows) do if S.Listable(r, showWaiting) then return r end end
end
-- Up Next (F187): Skip puts the row after the rest for this visit (x leaves it out for good)
function S.Skip(r)
    r.skipped = true
    local x = S.scan and S.scan.rows[r.id]
    if x then x.skipped = true end -- F378: a skipped scan row stays skipped when the scan is applied again
end
-- what the sale pays after the AH cut (the deposit comes back with a sale)
function S.YouGet(r) return r.gross and (r.gross - (r.cutC or 0)) or nil end
-- the last post of item id from this account (AuctionTools.SellAll): {price, qty, dur, at} or nil
function S.LastPost(id)
    local d = _G.TorporSimDB
    local p = type(d) == "table" and type(d.post) == "table" and d.post[id]
    return type(p) == "table" and num(p.last) and { price = p.last, qty = p.lastQty, dur = p.dur, at = p.at } or nil
end
-- "6 @ 80c · you get 4s 56c after the cut · last 77c" (the row has the total)
function S.UpNextText(r, coinF)
    local t = r.price and string.format("%d @ %s", r.qty or 0, coinF(r.price)) or string.format(L["%d · no AH price"], r.qty or 0)
    local g = S.YouGet(r)
    if g then t = t .. " · " .. string.format(L["you get %s after the cut"], coinF(g)) end
    local lp = S.LastPost(r.id)
    if lp then t = t .. " · " .. string.format(L["last %s"], coinF(lp.price)) end
    return t
end
-- the listing ladder with your price in it (F188): tiers {{unit, qty, mine}} cheapest first; price, qty = your post.
-- -> rows {unit, qty, mine, yours} and {total (others' quantity), below (others' quantity under your price), note}
function S.YourLadder(tiers, price, qty, coinF)
    coinF = coinF or function(c) return tostring(c) .. "c" end
    local rows, x, cheapest, put = {}, { total = 0, below = 0 }, nil, false
    local mine = { unit = price, qty = qty, yours = true }
    for _, t in ipairs(type(tiers) == "table" and tiers or {}) do
        local u, n = num(t.unit), num(t.qty) or 0
        if u then
            if not put and u > price then rows[#rows + 1] = mine; put = true end
            rows[#rows + 1] = { unit = u, qty = n, mine = t.mine }
            if not t.mine then
                x.total = x.total + n
                if u < price then x.below = x.below + n end
                cheapest = cheapest and min(cheapest, u) or u
            end
        end
    end
    if not put then rows[#rows + 1] = mine end
    if not cheapest then x.note = L["Nobody else lists it"]
    elseif price < cheapest then x.note = string.format(L["Cheapest by %s"], coinF(cheapest - price))
    elseif price == cheapest then x.note = L["Matches the cheapest"]
    else x.note = string.format(L["%d listed under your price"], x.below) end
    return rows, x
end
-- column sort (owner 2026-12-09): key "name" | "each" | "trend" | "net" | "deposit" | "qty"; kept / not-for-now rows stay last
S.SORT_KEY = { name = "name", each = "gross", trend = "trend", net = "value", deposit = "deposit", qty = "qty" }
function S.SortRows(rows, key, desc)
    local f = S.SORT_KEY[key] or "value"
    table.sort(rows, function(a, b)
        local ka, kb = a.kind and 3 or a.held and 2 or 1, b.kind and 3 or b.held and 2 or 1 -- F378: not-posted scan rows at the bottom
        if ka ~= kb then return ka < kb end
        local x, y = a[f], b[f]
        if f == "name" then x, y = tostring(x or ""):lower(), tostring(y or ""):lower() end
        if x == nil or y == nil then if x ~= y then return x ~= nil end return a.id < b.id end
        if x ~= y then if desc then return x > y end return x < y end
        return a.id < b.id
    end)
    return rows
end
-- where the item is, from the newest scans: "in bags" / "in reagent bag" / "in bank"; planned ones say what comes next
function S.Where(r)
    if r.bank then return r.planned and L["in bank · planned"] or L["in bank"] end
    local w = r.reagent and L["in reagent bag"] or L["in bags"]
    return r.planned and (w .. " · " .. L["ready to list"]) or w
end
-- once per capital visit with planned sales still in the bank: st = {city (the last reminded)}, zone now -> true to remind
S.CAPITALS = { ["Stormwind City"] = true, ["Ironforge"] = true, ["Darnassus"] = true, ["Orgrimmar"] = true, ["Thunder Bluff"] = true, ["Undercity"] = true }
function S.CityReminder(st, zone, n)
    if not S.CAPITALS[zone or ""] then st.city = nil; return false end -- left the city: the next visit reminds again
    if st.city == zone or (n or 0) <= 0 then return false end
    st.city = zone
    return true
end
function S.Left(rows, showWaiting) local n = 0; for _, r in ipairs(rows) do if S.Listable(r, showWaiting) then n = n + 1 end end return n end

-- header numbers over the shown rows: revenue (gross; vendor value for vendor-better rows), profit (net after cut and deposit, vendor
-- value for vendor-better rows), deposit, the counts
function S.Totals(rows, showWaiting)
    local t = { revenue = 0, profit = 0, deposit = 0, ready = 0, waiting = 0, kept = 0, notnow = 0 }
    for _, r in ipairs(rows) do
        if r.kind then t[r.kind] = (t[r.kind] or 0) + 1
        elseif r.state == "waiting" then t.waiting = t.waiting + 1 end
        if not r.kind and r.done ~= "ok" and (r.state ~= "waiting" or showWaiting) then
            if r.vendorBetter then t.revenue, t.profit = t.revenue + r.vendorTotal, t.profit + r.vendorTotal
            elseif r.price then t.revenue, t.profit, t.deposit = t.revenue + r.gross, t.profit + r.net, t.deposit + r.deposit end
        end
        if S.Listable(r, showWaiting) then t.ready = t.ready + 1 end
    end
    return t
end

-- posting, one click = one post. env = {combat, busy (AH throttle), money, post(r) -> count | nil, err}. q: the posts in flight,
-- oldest first. -> true when the post went out (the result comes as an event: S.OnResult)
function S.ListRow(q, r, env)
    r.msg = nil
    if env.combat then r.msg = L["Not in combat"]; return false end
    if env.busy then r.msg = L["The auction house is busy: click again"]; return false end
    if env.money and r.deposit and env.money < r.deposit then r.done, r.msg = "err", L["Not enough money for the deposit"]; return false end
    local n, err = env.post(r)
    if not n then r.done, r.msg = "err", err or L["Could not post"]; return false end
    r.pending = n; q[#q + 1] = r
    return true
end
-- the oldest post in flight: ok (listed), else failed with msg; throttled: dropped by the AH, the row stays to click again
function S.OnResult(q, ok, msg, throttled)
    local r = table.remove(q, 1)
    if not r then return nil end
    local n = r.pending or 0
    r.pending = nil
    if throttled then r.msg = L["The auction house is busy: click again"]
    elseif ok then
        r.qty, r.listed = (r.qty or 0) - n, (r.listed or 0) + n
        if r.qty <= 0 then r.qty, r.done = 0, "ok" end
        if r.planned then S.PlanDone(r.id); r.planned = nil end
        if r.scan and S.scan then S.scan.posted = S.scan.posted + 1 end -- F378: one auction per click
        r.msg = nil
        S.Calc(r)
    else r.done, r.msg = "err", msg or L["The auction house refused the post"] end
    return r
end

---------------------------------------------------------------- client reads
local function info(id) local CP = ns.Compat; if CP and CP.ItemInfo then return CP.ItemInfo(id) end end
-- -> {[id] = {id, qty, bound, quest, bag, slot}} from the bags (unbound stacks only count), and the bank as last seen
function S.ReadBags()
    local out, CC = {}, _G.C_Container
    local E = _G.Enum
    local rb = type(E) == "table" and type(E.BagIndex) == "table" and num(E.BagIndex.ReagentBag) -- the reagent bag (Forever: 5)
    for _, b in ipairs(ns.BagIDs()) do
        for s = 1, num(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id then
                local q = pc(CC and CC.GetContainerItemQuestInfo, b, s)
                local e = out[id] or { id = id, qty = 0, bound = true }
                out[id] = e
                if type(q) == "table" and (q.isQuestItem or q.questID) then e.quest = true end
                if not d.isBound then e.bound = false; e.qty = e.qty + (num(d.stackCount) or 1); e.bag, e.slot = e.bag or b, e.slot or s end
                if rb and b == rb and e.reagent == nil then e.reagent = true elseif b ~= rb then e.reagent = false end
            end
        end
    end
    return out
end
function S.ReadBank()
    local d = _G.TorporSimDB
    local k = ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?"))
    local e = type(d) == "table" and type(d.chars) == "table" and d.chars[k]
    local out = {}
    for _, x in ipairs(type(e) == "table" and type(e.bank) == "table" and e.bank or {}) do
        local id = type(x) == "table" and num(x[1])
        if id then out[id] = out[id] or { id = id, qty = 0, bank = true }; out[id].qty = out[id].qty + (num(x[2]) or 1) end
    end
    return out, type(e) == "table" and num(e.bankAt) or nil
end
local function wantedFn()
    local set = {}
    local B = ns.BiS
    for _, l in ipairs(B and B.Lists and pc(B.Lists) or {}) do for _, id in pairs(type(l.set) == "table" and l.set or {}) do if num(id) then set[num(id)] = true end end end
    return function(id) return set[id] or (ns.Wanted and pc(ns.Wanted, id) ~= nil) or false end
end
local function craftedSet()
    local set, CB = {}, ns.Crafts
    local known = CB and CB.Known and pc(CB.Known)
    for _, t in pairs(type(known) == "table" and known or {}) do for k, who in pairs(t) do local id = who == "" and num(tostring(k):match("^i(%d+)$")); if id then set[id] = true end end end
    return set
end
function S.AHKey() local A = ns.AH; return A and (A.open and A.openKey or (A.Mine and A.Mine())) or "Alliance" end
local function deposit(it, dur, key)
    local C, A = _G.C_AuctionHouse, ns.AH
    if A and A.open and type(C) == "table" and not it.bank then
        local d = C.CalculateCommodityDeposit and pc(C.CalculateCommodityDeposit, it.id, dur, it.qty)
        if not num(d) and it.bag and C.CalculateItemDeposit and _G.ItemLocation then
            local loc = pc(_G.ItemLocation.CreateFromBagAndSlot, _G.ItemLocation, it.bag, it.slot)
            d = loc and pc(C.CalculateItemDeposit, loc, dur, 1)
            if num(d) then d = d * it.qty end
        end
        if num(d) then return d / max(1, it.qty), true end
    end
    return S.EstDeposit(it.vendor, 1, dur, key), false
end

-- the quick scan -> rows (sale rows first by value, then kept / not for now), meta {at, bankAt, live}
function S.Scan(o)
    o = o or {}
    local c, R, M = cdb(), ns.PriceRule, ns.Market
    local key = S.AHKey()
    local items = S.ReadBags()
    local bank, bankAt = S.ReadBank()
    for id, e in pairs(bank) do if not items[id] then items[id] = e end end
    local LV = ns.Level
    local ctx = { class = LV and LV.PlayerClass and (LV.Real and LV.Real(LV.PlayerClass) or LV.PlayerClass()) or "", keep = c.keep, skip = c.skip,
        vendorSeen = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.vendorSeen or {}, wanted = wantedFn() }
    local crafted = o.crafted and craftedSet()
    local rows, live = {}, false
    local cut = M and M.Cut and M.Cut(key) or 0.05
    for id, it in pairs(items) do
        local name, _, _, _, _, _, _, _, _, _, sell, cls, sub, bind = info(id)
        it.name, it.vendor = name, num(sell) or 0
        it.quest = it.quest or num(cls) == 12
        it.food = num(cls) == 0 and num(sub) == 5
        if it.bank and num(bind) == 1 then it.bound = true end
        local kind, why = S.Classify(it, ctx)
        if kind ~= "hide" and it.qty > 0 and (not crafted or crafted[id]) then
            local _, s = R.Suggest(id, key)
            if s.price or it.vendor > 0 then
                local du, isLive = deposit(it, o.dur or 2, key)
                live = live or isLive
                local r = S.Row(it, s, { cut = cut, depUnit = du, waitPct = o.waitPct, price = (o.prices or {})[id] })
                r.kind, r.kindWhy, r.name, r.bag, r.reagent = kind, why, name, it.bag, it.reagent
                r.planned = o.planned and o.planned[id] and true or nil
                rows[#rows + 1] = r
            end
        end
    end
    local function rank(r) return r.kind and 2 or 1 end
    table.sort(rows, function(a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        if a.value ~= b.value then return a.value > b.value end
        return a.id < b.id
    end)
    return rows, { at = num(pc(_G.time)) or os.time(), bankAt = bankAt, live = live, key = key }
end

---------------------------------------------------------------- F378: post scan by group (spec tsm-ah-auctioning.md A4)
-- F187's Up Next grown into a group scan, one list: Post scan sends one SendSellSearchQuery per bag item that has an auction
-- operation (Groups.lua), one in flight, each when the throttle is ready; AuctionTools.PostRule (A3) turns the listings into a
-- price, a count and a reason. The rows join the Sell list (S.ApplyScan); List Next / the 'Post next' key posts the top ready row's
-- next single auction, one PostItem/PostCommodity per click. Items without an operation keep PriceRule.Suggest.
-- S.scan = {queue = {id}, lists = {[id] = {list, commodity}}, rows = {[id] = row}, inflight, retried, group, posted}
local function inGroup(path, group) return not group or path == group or path:sub(1, #group + 1) == group .. "/" end
-- bag items (unbound) in the group (and its sub-groups; nil = every group) whose group has an auction operation -> {id}
function S.ScanTargets(group)
    local G, out = ns.Groups, {}
    if not (G and G.ItemOp) then return out end
    for id, e in pairs(S.ReadBags()) do
        local p = not e.bound and not e.quest and (e.qty or 0) > 0 and G.GroupOf(id)
        if p and inGroup(p, group) and G.ItemOp(id, "auction") then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end
-- -> the number of items to search
function S.PostScanStart(group)
    local cs = ns.AuctionTools and ns.AuctionTools.cancel
    if cs and (cs.inflight or cs.queue[1]) then return nil, L["The cancel scan is running"] end
    local ids = S.ScanTargets(group)
    local n = #ids
    S.scan = { queue = ids, lists = {}, rows = {}, retried = {}, group = group, posted = 0, left = n }
    S.Pump()
    return n
end
-- sends the next query when nothing is in flight, the AH is open and the throttle is ready
function S.Pump()
    local sc, C = S.scan, _G.C_AuctionHouse
    if not (sc and not sc.inflight and sc.queue[1] and ns.AH and ns.AH.open) then return end
    if not (type(C) == "table" and C.SendSellSearchQuery and C.MakeItemKey) then return end
    if C.IsThrottledMessageSystemReady and pc(C.IsThrottledMessageSystemReady) == false then return end
    local id = table.remove(sc.queue, 1)
    sc.inflight = id
    -- MakeItemKey(id) leaves item level and suffix at 0: similar gear compares (spec A4)
    if not pcall(C.SendSellSearchQuery, pc(C.MakeItemKey, id), { { sortOrder = 0, reverseSort = false } }, true) then
        sc.inflight = nil; return S.Pump() -- the search errored: skip the item, never stall the scan
    end
    -- no answer in 10 s counts as a drop (retried once, then skipped): an unanswered search never stalls the scan
    local T, n = _G.C_Timer, (sc.sends or 0) + 1
    sc.sends = n
    if type(T) == "table" and T.After then T.After(10, function()
        if S.scan ~= sc or sc.inflight ~= id or sc.sends ~= n then return end
        S.OnScanEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
        local pg = S.page
        if pg and pg.IsVisible and pg:IsVisible() then pcall(pg.Rescan, pg) end
    end) end
end
local BAND_MAX = { 1800, 7200, 43200, 172800 } -- item results give a time-left band (0-3), not seconds
-- the sell search's listings of id now -> {{unit, qty, mine, seller, left}}
function S.ReadListings(id, commodity)
    local C, out = _G.C_AuctionHouse, {}
    if type(C) ~= "table" then return out end
    if commodity then
        for i = 1, min(num(pc(C.GetNumCommoditySearchResults, id)) or 0, 200) do
            local x = pc(C.GetCommoditySearchResultInfo, id, i)
            if type(x) == "table" and num(x.unitPrice) then
                out[#out + 1] = { unit = x.unitPrice, qty = num(x.quantity) or 0, mine = (num(x.numOwnerItems) or 0) >= (num(x.quantity) or 1),
                    seller = type(x.owners) == "table" and x.owners[1] or nil, left = num(x.timeLeftSeconds) }
            end
        end
    else
        local key = pc(C.MakeItemKey, id)
        for i = 1, min(num(pc(C.GetNumItemSearchResults, key)) or 0, 200) do
            local x = pc(C.GetItemSearchResultInfo, key, i)
            if type(x) == "table" and num(x.buyoutAmount) then
                out[#out + 1] = { unit = x.buyoutAmount, qty = num(x.quantity) or 1, mine = x.containsOwnerItem and true or false,
                    seller = type(x.owners) == "table" and x.owners[1] or nil, left = BAND_MAX[(num(x.timeLeft) or 3) + 1] }
            end
        end
    end
    return out
end
-- our characters (TorporSimDB.chars "Name-Realm") and the operation's whitelist "Bob, Eve" -> {[lower name] = true}
local function whitelist(text)
    local w = {}
    local d = _G.TorporSimDB
    for k in pairs(type(d) == "table" and type(d.chars) == "table" and d.chars or {}) do local n = tostring(k):match("^([^%-]+)"); if n then w[n:lower()] = true end end
    for n in tostring(text or ""):gmatch("[^,%s]+") do w[n:lower()] = true end
    return w
end
S.Whitelist = whitelist
-- the scan row of id from its stored listings and the bags now -> a Sell row with .reason, .held (not posted: why), .scan
function S.ScanRow(id)
    local sc, G, A, M = S.scan, ns.Groups, ns.AuctionTools, ns.Market
    local got = sc and sc.lists[id]
    local o, opName = G.ItemOp(id, "auction")
    if not (got and o and A and A.PostRule) then return nil end
    local key, it = S.AHKey(), S.ReadBags()[id] or { id = id, qty = 0 }
    local name, _, _, _, _, _, _, _, _, _, sell = info(id)
    it.vendor = num(sell) or 0
    local res
    if not G.OpValid("auction", opName) then res = { post = false, count = 0, each = 0, reason = L["price string invalid"] }
    else
        local v = {}
        for _, k in ipairs({ "min", "normal", "max", "undercut" }) do v[k] = (G.Price(id, "auction", k, key)) end
        local own = {}
        for _, a in ipairs(A.Owned and A.Owned() or {}) do if a.id == id then own[#own + 1] = a.unit end end
        local C = _G.C_AuctionHouse
        res = A.PostRule(o, v, got.list, { step = type(C) == "table" and C.SupportsCopperValues and pc(C.SupportsCopperValues) == false and 100 or 1,
            white = whitelist(o.whitelist), bags = it.qty, commodity = got.commodity, own = own,
            expires = name and A.ExpiresInARow and A.ExpiresInARow(name) or 0 })
    end
    local qty = res.post and res.count * res.each or it.qty
    local dur = num(o.duration) or 2
    local du = deposit({ id = id, qty = math.max(1, qty), bag = it.bag, slot = it.slot, vendor = it.vendor, bank = false }, dur, key)
    local r = S.Row({ id = id, qty = qty, vendor = it.vendor }, { price = res.price, why = "scan" }, { cut = M and M.Cut and M.Cut(key) or 0.05, depUnit = du })
    r.name, r.bag, r.reason, r.group = name, it.bag, res.reason, G.GroupOf(id)
    r.held = not res.post and res.reason or nil
    r.wait, r.state = false, "ready"
    r.scan = { count = res.count, each = res.each, bid = res.bid, dur = dur, commodity = got.commodity }
    r.skipped = sc.rows[id] and sc.rows[id].skipped or nil
    r.reposting = A.Reposting and A.Reposting(id) or nil -- F381: cancelled in the last 2 hours: it came back by mail
    return r
end
-- the scan over the Sell list's rows (bags may have changed: each is worked out again); prices typed this scan win
function S.ApplyScan(rows, typed)
    if not S.scan then return rows end
    for _, r in ipairs(rows or {}) do
        local x = not r.bank and not r.kind and not r.done and not r.pending and S.scan.lists[r.id] and S.ScanRow(r.id)
        if x then
            for _, k in ipairs({ "price", "qty", "depUnit", "reason", "held", "scan", "group", "sug", "reposting" }) do r[k] = x[k] end
            r.wait, r.state, r.why, r.s = false, "ready", "scan", x.s
            r.skipped = r.skipped or x.skipped
            if typed and typed[r.id] then r.price = typed[r.id] end
            S.Calc(r)
            S.scan.rows[r.id] = r
        end
    end
    return rows
end
-- "Herbs · undercut 2s 50c · 1 auction x 20"
function S.ScanText(r)
    local x = r.scan or {}
    return table.concat({ r.group or "", r.reason or "", string.format(x.count == 1 and L["%d auction x %d"] or L["%d auctions x %d"], x.count or 0, x.each or 0),
        r.reposting and L["reposting"] or "" }, " · ")
end
-- what List Next passes to AuctionTools.SellAll: a scan row posts its own quantity, duration and bid
function S.PostOpts(r, dur)
    local x = r.scan
    return { price = r.price, qty = x and x.each or r.qty, dur = x and x.dur or dur, bid = x and x.bid, confirmed = r.confirmed, minOk = r.minOk == r.price }
end
-- one search answered (or dropped, or the throttle is ready again)
function S.OnScanEvent(e, a)
    local sc = S.scan
    if not sc then return end
    if e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then return S.Pump() end
    if e == "AUCTION_HOUSE_CLOSED" then if sc.inflight then table.insert(sc.queue, 1, sc.inflight); sc.inflight = nil end return end
    if e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        local id = sc.inflight
        sc.inflight = nil
        if id and not sc.retried[id] then sc.retried[id] = true; table.insert(sc.queue, 1, id) end -- once, then it stays unscanned
        return S.Pump()
    end
    local commodity = e == "COMMODITY_SEARCH_RESULTS_UPDATED"
    if not commodity and e ~= "ITEM_SEARCH_RESULTS_UPDATED" then return end
    local id = commodity and num(a) or (type(a) == "table" and num(a.itemID))
    if not id or id ~= sc.inflight then return end -- someone else's search (Browse, the ladder)
    sc.inflight = nil
    sc.lists[id] = { list = S.ReadListings(id, commodity), commodity = commodity }
    sc.rows[id] = S.ScanRow(id)
    sc.left = #sc.queue
    S.Pump()
end
-- "Posted 14 auctions, 3 skipped, 2 below min" once the scan has nothing ready left; nil while it runs
function S.ScanSummary(rows)
    local sc = S.scan
    if not sc or sc.inflight or sc.queue[1] then return nil end
    local skipped, below = 0, 0
    for _, r in ipairs(rows or {}) do
        if r.scan then
            if S.Listable(r) then return nil end
            if r.skipped then skipped = skipped + 1 elseif r.held and r.held:find("^" .. L["below min"]) then below = below + 1 end
        end
    end
    return string.format(L["Posted %d auctions, %d skipped, %d below min"], sc.posted, skipped, below)
end
-- the 'Post next' key (Bindings.xml) and John's prepared button: the same as the List Next button
function S.PostNext() local pg = S.page; if pg and pg.PostNext then return pg.PostNext(pg) end end
_G.TorporSim_PostNext = function() pcall(S.PostNext) end
_G.BINDING_HEADER_TORPORSIM = "TorporSim"
_G.BINDING_NAME_TORPORSIM_POST_NEXT = L["Post next auction (Sell list)"]
-- John (F300): start a scan, read its rows, skip one; posting is a prepared button the player clicks
function S.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or S.toolsOn then return end
    S.toolsOn = true
    pcall(S.RegisterVendorTools) -- F268/F310 vendor tools (same registry, own guard)
    TL.Register("postscan.start", { kind = "action", desc = "Start a post scan at the open auction house: every bag item in a group with an auction operation (group: only that group and its sub-groups)",
        args = { group = { type = "string", max = 120 } }, returns = "{ items } | { err }",
        run = function(a)
            if not (ns.AH and ns.AH.open) then return { err = "open the auction house first" } end
            local n, why = S.PostScanStart(a.group)
            if not n then return { err = why } end
            return { items = n }
        end })
    TL.Register("postscan.rows", { kind = "read", desc = "The post scan's rows: price each, auctions x quantity, why (or why not posted), skipped",
        returns = "{ { id, name, price, count, each, reason, held, skipped } }",
        run = function()
            local out = {}
            for id, r in pairs(S.scan and S.scan.rows or {}) do
                out[#out + 1] = { id = id, name = r.name, price = r.price, count = r.scan and r.scan.count, each = r.scan and r.scan.each,
                    reason = r.reason, held = r.held and true or false, skipped = r.skipped and true or false }
            end
            table.sort(out, function(x, y) return x.id < y.id end)
            return out
        end })
    TL.Register("postscan.skip_item", { kind = "action", desc = "Skip an item in the post scan (moves it to the bottom, not posted)",
        args = { item = { type = "id", req = true } },
        run = function(a)
            local r = S.scan and S.scan.rows[a.item]
            if not r then return { ok = false, err = "not in the scan" } end
            S.Skip(r)
            if S.page and S.page.Paint then pcall(S.page.Paint, S.page) end
            return { ok = true }
        end })
    TL.Register("postscan.post_next", { kind = "prepare", desc = "A button that posts the next ready auction of the Sell list (one click, one post)",
        run = function() return { label = L["Post next auction"], click = S.PostNext } end })
end

---------------------------------------------------------------- the page
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local CHECK = " |TInterface\\Buttons\\UI-CheckBox-Check:14:14|t" -- a texture: the game font has no check mark
local function coin(c) local M = ns.Market; return c and M and M.Coin and M.Coin(floor(c + 0.5)) or "-" end
local GOLD_T, GREEN_T, RED_T, AMBER_T, MUTED_T = "|cffF0B938", "|cff4CC26A", "|cffD92B2B", "|cffFF9F1C", "|cff9AA1AD"
local function badge(t)
    if not t then return "" end
    local p = floor(t * 100 + 0.5)
    if p == 0 then return MUTED_T .. "0%|r" end
    return (p > 0 and GREEN_T or (p <= -10 and RED_T or AMBER_T)) .. string.format("%+d%%", p) .. "|r"
end
-- one row's money line: "6 @ 19s 40c = 1g 16s 40c"
function S.MathText(r) return r.price and string.format("%d @ %s = %s", r.qty, coin(r.price), coin(r.gross)) or string.format(L["%d · no AH price"], r.qty or 0) end

-- the ladder of item id (F188): the live commodity listings when the AH answered a search for it, else the last scan's
function S.TiersOf(id)
    local C, out = _G.C_AuctionHouse, {}
    if ns.AH and ns.AH.open and type(C) == "table" and C.GetNumCommoditySearchResults then
        for i = 1, min(num(pc(C.GetNumCommoditySearchResults, id)) or 0, 50) do
            local x = pc(C.GetCommoditySearchResultInfo, id, i)
            if type(x) == "table" and num(x.unitPrice) then out[#out + 1] = { unit = x.unitPrice, qty = num(x.quantity) or 0, mine = (num(x.numOwnerItems) or 0) > 0 } end
        end
        if #out > 0 then return out, true end
    end
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest, S.AHKey())
    local d = type(st) == "table" and type(st.dist) == "table" and st.dist[id]
    for i = 1, (type(d) == "table" and #d or 0) - 1, 2 do out[#out + 1] = { unit = num(d[i]), qty = num(d[i + 1]) or 0 } end
    return out, false
end
-- tooltip text: "Listed now" (or "Last scan"), up to 8 price steps with "Your price" in place, the note and the total listed
function S.LadderTip(r)
    local tiers, live = S.TiersOf(r.id)
    local rows, x = S.YourLadder(tiers, r.price, r.qty, coin)
    local out, shown = { (live and L["Listed now"] or L["Listed at the last scan"]) .. ": " .. x.note }, 0
    for _, t in ipairs(rows) do
        if t.yours then out[#out + 1] = GOLD_T .. string.format(L["> Your price  %s  x%d"], coin(t.unit), t.qty or 0) .. "|r"
        elseif shown < 8 then shown = shown + 1; out[#out + 1] = string.format("   %s  x%d%s", coin(t.unit), t.qty or 0, t.mine and (" " .. L["(yours)"]) or "") end
    end
    out[#out + 1] = string.format(L["Total listed: %d"], x.total)
    return table.concat(out, "\n")
end

function S.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local c = cdb()
    local V = { rows = {}, shown = {}, q = {}, dur = num(c.dur) or 2, prices = {}, waiting = false, crafted = false, hideLoss = false, showKept = false }
    f.V = V
    S.queue = V.q
    V.waitPct = num(c.waitPct) or 15
    -- header: counts left, Quick scan right
    local head = Th.Text(f, "", Th.C.text, true); head:SetPoint("TOPLEFT", 6, -6); head:SetWordWrap(false)
    local scanB = Th.Button(f, L["Quick scan"], 90, function() f:Rescan() end, true, 20); scanB:SetPoint("TOPRIGHT", -6, -4)
    scanB.tip = L["Read your bags again (and the bank as last seen)"]
    local mineB = Th.Button(f, L["My Auctions"], 96, nil, false, 20); mineB:SetPoint("RIGHT", scanB, "LEFT", -6, 0)
    mineB.tip = L["Your auctions: undercut, matched or sold, from the last scan"]
    -- the shared AH scan bar (AH.ProgressBar, the one on Market and the AH window): a scan started anywhere shows here too
    local A0 = ns.AH
    local pb = A0 and A0.ProgressBar and A0.ProgressBar(f, 380)
    if pb then pb:SetPoint("RIGHT", mineB, "LEFT", -8, 0); pcall(pb.SetFrameLevel, pb, (tonumber(pc(f.GetFrameLevel, f)) or 1) + 10) end
    f.scanBar = pb
    local status = Th.Text(f, "", Th.C.muted); status:SetPoint("RIGHT", mineB, "LEFT", -8, 0); status:SetJustifyH("RIGHT")
    head:SetPoint("RIGHT", status, "LEFT", -8, 0)
    local sums = Th.Text(f, "", Th.C.text); sums:SetPoint("TOPLEFT", 6, -26); sums:SetWordWrap(false)
    -- toggles
    local function toggle(label, get, set, tip)
        local b = Th.Button(f, "", 10, nil, false, 18)
        function b.paint() b:SetText((get() and (GREEN_T .. "[x]|r ") or "[ ] ") .. L[label]); local w = b:GetFontString() and num(b:GetFontString():GetStringWidth()); b:SetWidth(floor((w or #label * 6 + 24) + 12)) end
        b:SetScript("OnClick", function() set(not get()); b.paint(); f:Paint() end)
        b.tip = tip
        b.paint()
        return b
    end
    local tCraft = toggle("Crafted only", function() return V.crafted end, function(v) V.crafted = v; f:Rescan() end, L["Only items you can craft"])
    tCraft:SetPoint("TOPLEFT", 6, -44)
    local tLoss = toggle("Hide losses", function() return V.hideLoss end, function(v) V.hideLoss = v end, L["Hide rows where the auction house pays less than the vendor"])
    tLoss:SetPoint("LEFT", tCraft, "RIGHT", 4, 0)
    local tWait = toggle("Show waiting", function() return V.waiting end, function(v) V.waiting = v end, L["Show the items John says to hold for now"])
    tWait:SetPoint("LEFT", tLoss, "RIGHT", 4, 0)
    local tKept = toggle("Show kept", function() return V.showKept end, function(v) V.showKept = v end, L["Show kept and not-for-now items (to undo Keep or x)"])
    tKept:SetPoint("LEFT", tWait, "RIGHT", 4, 0)
    local waitB = Th.Button(f, "", 96, nil, false, 18); waitB:SetPoint("LEFT", tKept, "RIGHT", 4, 0)
    waitB.tip = L["John says wait when the lowest is this far under the average"]
    local function paintWait() waitB:SetText(string.format(L["Wait at -%d%%"], V.waitPct)) end
    waitB:SetScript("OnClick", function() V.waitPct = ({ [10] = 15, [15] = 20, [20] = 25, [25] = 10 })[V.waitPct] or 15; c.waitPct = V.waitPct; paintWait(); f:Rescan() end)
    paintWait()
    -- "Vendor all at the merchant": only the vendor-better rows, each row's button sells one stack (a click per item: the game's rule)
    local vendB = Th.Button(f, L["Vendor all at the merchant"], 160, function() V.vendorOnly = not V.vendorOnly; f:Paint() end, false, 18)
    -- F378: Post scan (the open AH answers one sell search per grouped bag item) and which group it scans
    local pscanB = Th.Button(f, L["Post scan"], 80, function() if ns.AH and ns.AH.open then S.PostScanStart(V.scanGroup); f:Rescan() end end, true, 18)
    pscanB:SetPoint("TOPRIGHT", -6, -26)
    pscanB.tip = L["Search the auction house for every bag item in a group with an auction operation: price, auctions and why per row (Groups page)"]
    local pgroupB = Th.Button(f, "", 120, function()
        local G, opts = ns.Groups, { false }
        for _, p in ipairs(G and G.Paths() or {}) do if G.Op(p, "auction") then opts[#opts + 1] = p end end
        local nx = 1
        for i, p in ipairs(opts) do if p == (V.scanGroup or false) then nx = i % #opts + 1 end end
        V.scanGroup = opts[nx] or nil
        f:Paint()
    end, false, 18)
    pgroupB:SetPoint("RIGHT", pscanB, "LEFT", -4, 0)
    pgroupB.tip = L["The group the post scan searches (with its sub-groups); click for the next"]
    sums:SetPoint("RIGHT", pgroupB, "LEFT", -8, 0) -- the money line stops short of the scan buttons
    vendB:SetPoint("RIGHT", pgroupB, "LEFT", -4, 0); vendB:Hide()
    vendB.tip = L["Lists only what the vendor pays more for; click Vendor on each"]
    local allWaitB = Th.Button(f, L["Sell All Waiting"], 110, function() for _, r in ipairs(V.rows) do if r.state == "waiting" and not r.kind then r.anyway = true end end; V.waiting = true; tWait.paint(); f:Paint() end, false, 18)
    allWaitB:SetPoint("LEFT", waitB, "RIGHT", 4, 0)
    allWaitB.tip = L["Mark every waiting item Sell anyway (posted at the average, not the low price)"]
    -- column heads (right-aligned numbers)
    local COLS = { { "Each / total", 150 }, { "Trend", 44 }, { "Net", 92 }, { "Deposit", 62 } }
    local CTRL = 36 + 4 + 76 + 4 + 64 + 4 + 40 + 4 + 18 + 8 -- qty, price, List, Keep, x
    local x = -(CTRL + 22)
    -- clickable heads (owner 2026-12-09: "allow me to sort here"), ^ / v on the sorted one, remembered; Net descending by default
    c.sort = c.sort or "net"; if c.desc == nil then c.desc = true end
    local heads = {}
    local function colHead(text, key, w, point, hx, just) -- not "head": that is the "Ready to sell" line Paint writes
        local b = _G.CreateFrame("Button", nil, f); b:SetSize(w, 14); b:SetPoint(point, hx, -68)
        local t = Th.Text(b, L[text], Th.C.gold); t:SetAllPoints(); t:SetJustifyH(just)
        b.t, b.label, b.key = t, L[text], key
        b:SetScript("OnClick", function() if c.sort == key then c.desc = not c.desc else c.sort, c.desc = key, key ~= "name" end; f:Paint() end)
        heads[#heads + 1] = b
    end
    colHead("Item", "name", 160, "TOPLEFT", 32, "LEFT")
    local HK = { "each", "trend", "net", "deposit" }
    for i = #COLS, 1, -1 do
        colHead(COLS[i][1], HK[i], COLS[i][2], "TOPRIGHT", x, "RIGHT")
        x = x - COLS[i][2] - 6
    end
    colHead("Qty / price", "qty", 90, "TOPRIGHT", -(22 + 18 + 4 + 40 + 4 + 64 + 4 + 8) + 0, "RIGHT")
    local function paintHeads() for _, b in ipairs(heads) do b.t:SetText(b.label .. (c.sort == b.key and (c.desc and " v" or " ^") or "")) end end
    -- "Plan all in bank": the shown bank rows
    local planAll = Th.Button(f, L["Plan all in bank"], 110, function()
        for _, r in ipairs(V.shown or {}) do if r.bank and not r.kind and not r.planned then S.TogglePlan(r) end end
        f:Rescan()
    end, false, 18)
    planAll.tip = L["Plans every bank row shown (with the filters): John reminds you at the bank"]
    planAll:SetPoint("LEFT", allWaitB, "RIGHT", 4, 0)
    local hr = Th.Fill(f, Th.C.border); hr:SetHeight(1); hr:SetPoint("TOPLEFT", 0, -82); hr:SetPoint("TOPRIGHT", 0, -82)
    local function box(p, w)
        local ok, eb = pcall(_G.CreateFrame, "EditBox", nil, p, "InputBoxTemplate")
        if not ok then eb = _G.CreateFrame("EditBox", nil, p) end
        eb:SetSize(w, 18); eb:SetAutoFocus(false); eb:SetJustifyH("RIGHT")
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        return eb
    end
    local list
    local function makeRow(p)
        local r = Th.Row(p, 30)
        r.val:Hide(); r.sub:ClearAllPoints()
        r.icon:SetSize(22, 22); r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", 4, 0)
        r.x = Th.Button(r, "x", 18, nil, false, 18); r.x:SetPoint("RIGHT", -8, 0); r.x.tip = L["Not for now: leave it out of the sale (undo under Show kept)"]
        r.keep = Th.Button(r, L["Keep"], 40, nil, false, 18); r.keep:SetPoint("RIGHT", r.x, "LEFT", -4, 0)
        r.list = Th.Button(r, L["List"], 64, nil, true, 18); r.list:SetPoint("RIGHT", r.keep, "LEFT", -4, 0)
        r.price = box(r, 70); r.price:SetPoint("RIGHT", r.list, "LEFT", -6, 0)
        r.qty = box(r, 30); r.qty:SetPoint("RIGHT", r.price, "LEFT", -8, 0); r.qty:SetNumeric(true)
        r.cols = {}
        local x2 = -(CTRL + 2)
        for i = #COLS, 1, -1 do
            local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); t:SetWidth(COLS[i][2]); t:SetPoint("RIGHT", x2, 5)
            r.cols[i] = t; x2 = x2 - COLS[i][2] - 6
        end
        r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 1); r.name:SetPoint("RIGHT", r.cols[1], "LEFT", -6, 0)
        r.sub:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, -1); r.sub:SetPoint("RIGHT", r.qty, "LEFT", -10, 0)
        r.x:SetScript("OnClick", function(self) local d = self:GetParent().d; if d then c.skip[d.id] = not c.skip[d.id] or nil; f:Rescan() end end)
        r.keep:SetScript("OnClick", function(self) local d = self:GetParent().d; if d then c.keep[d.id] = not c.keep[d.id] or nil; f:Rescan() end end)
        r.list:SetScript("OnClick", function(self) local d = self:GetParent().d; if d then f:ListOne(d) end end)
        r.qty:SetScript("OnEnterPressed", function(self) local d = self:GetParent().d; if d then d.qty = math.min(max(1, num(self:GetText()) or d.qty), d.have or d.qty); S.Calc(d) end; self:ClearFocus(); f:Paint() end)
        r.price:SetScript("OnEnterPressed", function(self)
            local d, Sh = self:GetParent().d, ns.Shop
            local v = Sh and Sh.ParseCoin and Sh.ParseCoin(self:GetText())
            if d and v and v > 0 then d.price = v; V.prices[d.id] = v; S.Calc(d) end
            self:ClearFocus(); f:Paint()
        end)
        r:SetScript("OnClick", function(self) if self.d then V.sel = self.d; f:Paint() end end)
        r:SetScript("OnEnter", function(self)
            local G, d = _G.GameTooltip, self.d
            if not (G and d) then return end
            G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. d.id)
            local R = ns.PriceRule
            if d.reason then G:AddLine(d.held and (L["Not posted"] .. ": " .. d.held) or S.ScanText(d), 0.94, 0.72, 0.22, true)
            elseif R and d.price then G:AddLine(R.Reason(d.s), 0.94, 0.72, 0.22, true) end
            G:AddLine(string.format(L["AH cut %s · deposit %s%s · vendor %s"], coin(d.cutC or 0), coin(d.deposit or 0), V.meta and V.meta.live and "" or L[" (estimate)"], coin(d.vendorTotal)), 0.6, 0.63, 0.68, true)
            if d.price then for line in S.LadderTip(d):gmatch("[^\n]+") do G:AddLine(line, 0.85, 0.85, 0.85) end end
            G:Show()
        end)
        return r
    end
    local function render(r, i)
        local d = V.shown[i]
        r.d = d
        local n, ic, q
        local M = ns.Market
        if M and M.Info then n, ic, q = M.Info(d.id) end
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText((n or d.name or ("#" .. d.id)) .. " " .. (d.planned and GOLD_T or MUTED_T) .. S.Where(d) .. "|r")
        local col = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(col[1], col[2], col[3])
        if d == V.sel then r.bg:Show() else r.bg:Hide() end
        local sub
        if d.kind then sub = MUTED_T .. (d.kind == "kept" and L["Kept"] or L["Not for now"]) .. ": " .. d.kindWhy .. "|r"
        elseif d.done == "ok" then sub = GREEN_T .. L["Listed"] .. CHECK .. "|r"
        elseif d.done == "err" then sub = RED_T .. (d.msg or L["Could not post"]) .. "|r"
        elseif d.pending then sub = MUTED_T .. L["Posting..."] .. "|r"
        elseif d.held then sub = MUTED_T .. L["Not posted"] .. ": " .. d.held .. (d.group and (" · " .. d.group) or "") .. "|r"
        elseif d.msg then sub = AMBER_T .. d.msg .. "|r"
        elseif d.state == "waiting" and not d.anyway then sub = GOLD_T .. S.WaitText(d, coin) .. "|r"
        elseif d.vendorBetter then sub = RED_T .. (S.VendorWarn(d, coin) or string.format(L["vendor is better: %s"], coin(d.vendorTotal))) .. "|r"
        elseif d.reason then sub = MUTED_T .. S.ScanText(d) .. "|r"
        else sub = MUTED_T .. (ns.PriceRule and ns.PriceRule.Reason(d.s) or "") .. "|r" end
        if d.listed and not d.done then sub = GREEN_T .. string.format(L["Listed %d"] .. CHECK, d.listed) .. "|r · " .. sub end
        r.sub:SetText(sub)
        r.cols[1]:SetText(S.MathText(d))
        r.cols[2]:SetText(badge(d.trend))
        r.cols[3]:SetText(d.vendorBetter and (AMBER_T .. L["vendor"] .. "|r " .. coin(d.vendorTotal)) or (d.net and ((d.net < 0 and RED_T or "") .. coin(d.net)) or "-"))
        r.cols[4]:SetText(d.price and (coin(d.deposit) .. (V.meta and V.meta.live and "" or "~")) or "-")
        local ahOpen = ns.AH and ns.AH.open
        if d.bank and not d.kind then -- in the bank: plan it (taken out on the next bank visit), a second click unplans
            r.list:SetText(d.planned and L["Planned"] or L["Plan"]); r.list:SetWidth(64); r.list:Show(); r.list:SetEnabled(true)
            r.list.tip = d.planned and L["Planned: John reminds you at the bank. Click to unplan"] or L["Plan to sell: take it out on your next bank visit"]
        end
        local vend = d.vendorBetter and not d.kind and not d.bank and S.MerchantOpen()
        if not d.bank then
            local canList = vend or (ahOpen and d.price and not d.kind and not d.done and not d.pending and (d.qty or 0) > 0)
            r.list:SetText(vend and L["Vendor"] or d.state == "waiting" and not d.anyway and L["Sell anyway"] or L["List"])
            r.list:SetWidth(d.state == "waiting" and not d.anyway and 76 or 64)
            r.list:SetShown(not d.kind); r.list:SetEnabled(canList and true or false)
            r.list.tip = vend and L["Sell a stack to the merchant"] or not ahOpen and L["Open the auction house to post"]
                or d.vendorBetter and L["Under vendor price: asks first"] or nil
        end
        r.keep:SetText(d.kind == "kept" and c.keep[d.id] and L["Unkeep"] or L["Keep"]); r.keep:SetShown(not d.kind or (d.kind == "kept" and c.keep[d.id]) and true or false)
        r.x:SetText(d.kind == "notnow" and c.skip[d.id] and "+" or "x"); r.x:SetShown(not d.kind or (d.kind == "notnow" and c.skip[d.id]) and true or false)
        r.qty:SetShown(not d.kind); r.price:SetShown(not d.kind and d.price and true or false)
        if not r.qty:HasFocus() then r.qty:SetText(tostring(d.qty or 0)) end
        if not r.price:HasFocus() then r.price:SetText(d.price and M and M.Plain and M.Plain(coin(d.price)) or "") end
        r:SetAlpha((d.kind or d.held or d.skipped or d.done == "ok") and 0.55 or 1)
    end
    list = P.NewList(f, "TorporSimSellScroll", 10, 30, makeRow, render, 0, -86, 600).fill(22, 62)
    -- My price strip (the selected row) and the footer
    local myL = Th.Text(f, "", Th.C.text); myL:SetPoint("BOTTOMLEFT", 6, 40); myL:SetWordWrap(false)
    local myBox = box(f, 90); myBox:SetPoint("LEFT", myL, "RIGHT", 8, 0); myBox:SetJustifyH("LEFT")
    local function setMy(v) local R = ns.PriceRule; if V.sel and R then R.SetMy(V.sel.id, v); V.prices[V.sel.id] = nil; f:Rescan() end end
    local mySet = Th.Button(f, L["Set"], 44, function() local Sh = ns.Shop; setMy(Sh and Sh.ParseCoin and Sh.ParseCoin(myBox:GetText())); myBox:ClearFocus() end, false, 18)
    mySet:SetPoint("LEFT", myBox, "RIGHT", 6, 0)
    local myClear = Th.Button(f, L["Clear"], 50, function() setMy(nil) end, false, 18); myClear:SetPoint("LEFT", mySet, "RIGHT", 4, 0)
    -- F378: the post scan's progress / end summary, right of the My price line
    local scanT = Th.Text(f, "", Th.C.text); scanT:SetPoint("BOTTOMRIGHT", -8, 40); scanT:SetJustifyH("RIGHT"); scanT:SetWordWrap(false)
    local myNote = Th.Text(f, "", Th.C.muted); myNote:SetPoint("LEFT", myClear, "RIGHT", 8, 0); myNote:SetPoint("RIGHT", scanT, "LEFT", -8, 0); myNote:SetWordWrap(false)
    myBox:SetScript("OnEnterPressed", function() mySet:Click() end)
    local durB = Th.Button(f, "", 90, function() V.dur = V.dur % 3 + 1; c.dur = V.dur; f:Rescan() end, false, 22); durB:SetPoint("BOTTOMLEFT", 6, 6)
    durB.tip = L["Auction duration: 2, 8 or 24 hours (the deposit grows with it); remembered"]
    local depT = Th.Text(f, "", Th.C.text); depT:SetPoint("LEFT", durB, "RIGHT", 0, 0); depT:Hide() -- the deposit total reads in the sums line
    local nextB = Th.Button(f, "", 170, nil, true, 26); nextB:SetPoint("BOTTOMRIGHT", -8, 4)
    -- Up Next (F187): the row List Next posts, with what it pays after the cut and the last post; Skip moves on (this visit only)
    local skipB = Th.Button(f, L["Skip"], 50, function() local r = S.Next(V.shown, V.waiting); if r then S.Skip(r) end; f:Paint() end, false, 22)
    skipB:SetPoint("RIGHT", nextB, "LEFT", -6, 0); skipB.tip = L["Skip this one for now: the next item is up (x leaves it out for good)"]
    local upIcon = Th.Icon and Th.Icon(f, 18)
    if upIcon then upIcon:SetPoint("LEFT", durB, "RIGHT", 14, 0); upIcon:Hide() end
    -- F040: the merchant auto routine's switches in a flyout over the footer (no new window)
    local mB = Th.Button(f, "", 130, nil, false, 22); mB:SetPoint("RIGHT", skipB, "LEFT", -8, 0)
    mB.tip = L["Selling junk and repairing at a merchant: the switches and your junk list"]
    local fly = _G.CreateFrame("Frame", nil, f)
    fly:SetSize(300, 5 * 22 + 10); fly:SetPoint("BOTTOMRIGHT", mB, "TOPRIGHT", 0, 4); pcall(fly.SetFrameLevel, fly, (tonumber(pc(f.GetFrameLevel, f)) or 1) + 20)
    if Th.Backdrop then pcall(Th.Backdrop, fly, Th.C.panel, Th.C.border) end
    fly:Hide()
    local AUTO_ROWS = { { "sellJunk", "Sell grey items and my junk list" }, { "repair", "Repair" }, { "guildRepair", "Repair with guild funds first" } }
    local fRows = {}
    for i, r in ipairs(AUTO_ROWS) do
        local b = Th.Button(fly, "", 290, function() S.SetAutoOpt(r[1], not S.AutoOpt(r[1])); f:Paint() end, false, 20)
        b:SetPoint("TOPLEFT", 5, -5 - (i - 1) * 22); fRows[i] = b
    end
    local junkT = Th.Text(fly, "", Th.C.text); junkT:SetPoint("TOPLEFT", 9, -5 - 3 * 22 - 4)
    local junkClear = Th.Button(fly, L["Clear"], 50, function() S.AutoDB().junk = {}; f:Paint() end, false, 18); junkClear:SetPoint("TOPRIGHT", -5, -5 - 3 * 22)
    junkT:SetPoint("RIGHT", junkClear, "LEFT", -6, 0); junkT:SetWordWrap(false)
    local chordB = Th.Button(fly, "", 290, function()
        local db, nx = S.AutoDB(), S.CHORD_ORDER[1]
        for i, k in ipairs(S.CHORD_ORDER) do if k == db.chord then nx = S.CHORD_ORDER[i % #S.CHORD_ORDER + 1] end end
        db.chord = nx; f:Paint()
    end, false, 20)
    chordB:SetPoint("TOPLEFT", 5, -5 - 4 * 22); chordB.tip = L["The click on a bag item that puts it on (or takes it off) your junk list"]
    mB:SetScript("OnClick", function() fly:SetShown(not fly:IsShown()); f:Paint() end)
    local function paintAuto()
        local on = S.AutoOpt("sellJunk") or S.AutoOpt("repair")
        mB:SetText(L["Merchant"] .. ": " .. (on and (GREEN_T .. L["auto"] .. "|r") or L["off"]))
        for i, r in ipairs(AUTO_ROWS) do fRows[i]:SetText((S.AutoOpt(r[1]) and (GREEN_T .. "[x]|r ") or "[ ] ") .. L[r[2]]) end
        local n = 0
        for _ in pairs(S.AutoDB().junk) do n = n + 1 end
        junkT:SetText(string.format(L["Junk list: %.0f items"], n)); junkClear:SetEnabled(n > 0)
        local ch = S.CHORDS[S.AutoDB().chord]
        chordB:SetText(string.format(L["Add to junk list: %s+%s-click a bag item"], ch[1], ch[2] == "RightButton" and L["Right"] or L["Left"]))
    end
    local foot = Th.Text(f, "", Th.C.muted); foot:SetPoint("LEFT", upIcon or durB, "RIGHT", upIcon and 4 or 14, 0); foot:SetPoint("RIGHT", mB, "LEFT", -10, 0); foot:SetWordWrap(false)

    local function env()
        local C = _G.C_AuctionHouse
        local ready = type(C) == "table" and C.IsThrottledMessageSystemReady and pc(C.IsThrottledMessageSystemReady)
        return { combat = pc(_G.InCombatLockdown) and true or false, busy = ready == false, money = num(pc(_G.GetMoney)),
            post = function(r)
                local A = ns.AuctionTools
                if not (A and A.SellAll) then return nil, L["Posting is not available"] end
                r.before = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, r.id)) or 0
                return A.SellAll(r.id, S.PostOpts(r, V.dur))
            end }
    end
    function f.ListOne(_, d) -- one hardware click: Plan (in the bank), Vendor (merchant open), Sell anyway (first click on a waiting row) or one post
        if d.bank then S.TogglePlan(d); f:Rescan(); return end
        if d.vendorBetter and S.MerchantOpen() then S.VendorOne(d.id); return end
        if not (ns.AH and ns.AH.open) then return end
        if d.vendorBetter and not d.confirmed then -- under vendor: "List below vendor price anyway?" first
            S.ConfirmPost(d, function()
                d.confirmed = true
                local function go() S.ListRow(V.q, d, env()); f:Paint() end
                if not S.AskMin(d, go) then go() end -- under vendor and under the group min: both asks, each its own click
            end)
            return
        end
        if d.state == "waiting" and not d.anyway then d.anyway = true; d.price = V.prices[d.id] or d.price; f:Paint(); return end
        if S.AskMin(d, function() S.ListRow(V.q, d, env()); f:Paint() end) then return end
        S.ListRow(V.q, d, env()); f:Paint()
    end
    function f.PostNext() -- List Next, the 'Post next' key (Bindings.xml) and John's prepared button: one post per press
        if not (ns.AH and ns.AH.open) then return end
        local r = S.Next(V.shown, V.waiting)
        if r and S.AskMin(r, function() S.ListRow(V.q, r, env()); f:Paint() end) then return end
        if r then S.ListRow(V.q, r, env()) end
        f:Paint()
    end
    nextB:SetScript("OnClick", function() f.PostNext() end)
    function f.Paint()
        pcall(function()
            local shown = {}
            for _, r in ipairs(V.rows) do
                local ok = (not r.kind or V.showKept) and (r.state ~= "waiting" or V.waiting or r.kind)
                if ok and V.hideLoss and not r.kind and (r.vendorBetter or (r.net or 0) < 0) then ok = false end
                if V.vendorOnly and S.MerchantOpen() and not (r.vendorBetter and not r.kind) then ok = false end
                if ok then shown[#shown + 1] = r end
            end
            S.SortRows(shown, c.sort, c.desc)
            paintHeads()
            V.shown = shown
            local t = S.Totals(V.rows, V.waiting)
            head:SetText(string.format(L["Ready to sell: %s%d|r   Waiting: %d   Kept: %d   Not for now: %d"], GREEN_T, t.ready, t.waiting, t.kept, t.notnow))
            local vn, vt = S.VendorThese(V.rows)
            sums:SetText(string.format(L["Potential revenue: %s   Estimated profit: %s%s"], coin(t.revenue), coin(t.profit), V.meta and V.meta.live and "" or (MUTED_T .. L["  (estimate: auction house closed)"] .. "|r"))
                .. "   " .. L["Deposit total:"] .. " " .. coin(t.deposit)
                .. (vn > 0 and ("   " .. RED_T .. string.format(L["Vendor these: %d items, %s"], vn, "|r" .. coin(vt))) or ""))
            vendB:SetShown(vn > 0 and S.MerchantOpen())
            local M = ns.Market
            local ago = V.meta and M and M.Age and M.Age((num(pc(_G.time)) or 0) - V.meta.at) or "?"
            status:SetText(V.meta and (ago == L["now"] and L["Scanned just now"] or string.format(L["Last scan %s ago"], ago)) or "")
            durB:SetText(string.format(L["Duration: %dh"], S.DUR_HOURS[V.dur]))
            depT:SetText(L["Deposit total:"] .. " " .. coin(t.deposit))
            local open, left = ns.AH and ns.AH.open, S.Left(V.shown, V.waiting)
            nextB:SetText(string.format(S.scan and L["Post Next (%d left)"] or L["List Next (%d left)"], left));
            pgroupB:SetText(L["Group"] .. ": " .. (V.scanGroup or L["All"])); pscanB:SetEnabled(open and true or false) nextB:SetEnabled((open and left > 0) and true or false)
            local up = S.Next(V.shown, V.waiting)
            skipB:SetShown(up and true or false)
            if upIcon then
                local _, ic, q = nil, nil, nil
                if up and M and M.Info then _, ic, q = M.Info(up.id) end
                if up then upIcon:SetItem(ic or QMARK, q); upIcon:Show() else upIcon:Hide() end
            end
            local sc, sum = S.scan, S.ScanSummary(V.rows)
            scanT:SetText(sc and (sc.inflight or sc.queue[1]) and (GOLD_T .. string.format(L["Post scan: %d to search"], #sc.queue + (sc.inflight and 1 or 0)) .. "|r")
                or sum and (GREEN_T .. sum .. "|r") or "")
            foot:SetText((up and (GOLD_T .. L["Up next:"] .. "|r " .. S.UpNextText(up, coin)) -- the icon names the item (its row is in the list)
                or (not open and L["AH closed"] or ""))) -- the long hint is List Next's tooltip: the footer also holds Merchant at 840 px
            nextB.tip = up and S.LadderTip(up) or (not open and L["Open the auction house to post; prices are from your last scans and TSM."] or nil)
            local sel = V.sel
            myL:SetText(sel and string.format(L["My price for %s:"], sel.name or ("#" .. sel.id)) or L["My price: pick a row"])
            local my = sel and ns.PriceRule and ns.PriceRule.My(sel.id)
            if not myBox:HasFocus() then myBox:SetText(my and M and M.Plain(coin(my)) or "") end
            myNote:SetText(sel and (my and L["Set: posts at this price"] or L["Not set, the AH price is used"]) or "")
            for _, b in ipairs({ myBox, mySet, myClear }) do b:SetShown(sel and true or false) end
            tCraft.paint(); tLoss.paint(); tWait.paint(); tKept.paint()
            paintAuto()
            list.update(#shown)
        end)
    end
    function f.Rescan()
        pcall(function()
            local old = {}
            for _, r in ipairs(V.rows) do old[r.id] = r end
            local rows, meta = S.Scan({ dur = V.dur, waitPct = V.waitPct, crafted = V.crafted, prices = V.prices, planned = S.Planned() })
            for _, r in ipairs(rows) do -- keep what happened this session (listed, failed, Sell anyway)
                local o = old[r.id]
                r.have = r.qty
                if o then r.anyway, r.listed = o.anyway, o.listed; if o.done or o.pending then r.done, r.pending, r.msg, r.qty = o.done, o.pending, o.msg, o.qty; S.Calc(r) end end
                for i, p in ipairs(V.q) do if p.id == r.id then V.q[i] = r end end
                if V.sel and V.sel.id == r.id then V.sel = r end
            end
            S.ApplyScan(rows, V.prices) -- F378: grouped items take the post scan's price, count and reason
            V.rows, V.meta = rows, meta
        end)
        f:Paint()
    end
    S.BuildMine(f, mineB, { sums })
    S.page = f
    return f
end

-- My Auctions (F189): a view over the Sell list (no new window). Counters, a filter, one row per auction, and "Cancel Undercut (N)":
-- one cancel per click (CancelAuction needs a hardware event). Undercut / matched come from the last scan of this AH.
S.MINE_FILTERS = { "all", "undercut", "sold" }
S.MINE_LABEL = { all = "All", undercut = "Undercut", sold = "Sold" }
local STATUS_T = { undercut = RED_T, matched = AMBER_T, lowest = GREEN_T, sold = GOLD_T, unknown = MUTED_T }
-- the status cell: "Undercut 20%", "Matched", "Lowest", "Sold", "No scan"
function S.StatusText(r)
    local t = r.status == "undercut" and string.format(L["Undercut %d%%"], r.pct or 0)
        or L[({ matched = "Matched", lowest = "Lowest", sold = "Sold", unknown = "No scan" })[r.status] or "?"]
    return (STATUS_T[r.status] or "") .. t .. "|r"
end
-- "Yours 1s · lowest 80c · 7 ahead · 1 h left"
function S.MineLine(r, age)
    local t = string.format(L["Yours %s"], coin(r.unit)) .. (r.qty > 1 and (" x" .. r.qty) or "")
    if r.status == "sold" then return t end
    if r.lowest then t = t .. " · " .. string.format(L["lowest %s"], coin(r.lowest)) end
    if (r.ahead or 0) > 0 then t = t .. " · " .. string.format(L["%d ahead"], r.ahead) end
    if r.left and age then t = t .. " · " .. string.format(L["%s left"], age(r.left)) end
    if r.verdict and r.verdict.text then -- F381: the cancel scan's verdict
        t = t .. " · " .. (r.verdict.act == "cancel" and AMBER_T or MUTED_T) .. r.verdict.text .. "|r"
        if r.verdict.cost and r.verdict.cost > 0 then t = t .. " · " .. string.format(L["fee %s"], coin(r.verdict.cost)) end
    end
    return t
end
function S.MineModel()
    local A, H, PH = ns.AuctionTools, ns.AH, ns.PriceHistory
    local C = _G.C_AuctionHouse
    local owned = type(C) == "table" and C.GetOwnedAuctions and pc(C.GetOwnedAuctions) or {}
    local st = H and H.Latest and pc(H.Latest, S.AHKey())
    local now = num(pc(_G.time)) or os.time()
    local sold7 = 0
    for _, x in ipairs(PH and PH.Sales and pc(PH.Sales, nil, now - 7 * 86400) or {}) do if x.k == "sold" then sold7 = sold7 + (num(x.q) or 1) end end
    return A.MyAuctions(owned, st, { sold7 = sold7 })
end
function S.BuildMine(f, mineB, under) -- under: the Sell header lines the view covers
    local Th, P, A = ns.Theme, ns.Panels, ns.AuctionTools
    if not (A and A.MyAuctions) then mineB:Hide(); return end
    local c = cdb()
    local mf = _G.CreateFrame("Frame", nil, f)
    mf:SetPoint("TOPLEFT", 0, -24); mf:SetPoint("BOTTOMRIGHT", 0, 0); mf:EnableMouse(true); mf:Hide()
    pcall(mf.SetFrameLevel, mf, (num(pc(f.GetFrameLevel, f)) or 1) + 20)
    local bg = Th.Fill(mf, Th.C.bg or Th.C.panel, "BACKGROUND"); bg:SetAllPoints()
    local counts = Th.Text(mf, "", Th.C.text); counts:SetPoint("TOPLEFT", 6, -4); counts:SetWordWrap(false)
    local filtB = Th.Button(mf, "", 110, nil, false, 18); filtB:SetPoint("TOPRIGHT", -6, -2)
    filtB.tip = L["Show all, only undercut or only sold auctions"]
    local note = Th.Text(mf, "", Th.C.muted); note:SetPoint("TOPLEFT", 6, -22); note:SetPoint("RIGHT", mf, "RIGHT", -8, 0); note:SetWordWrap(false)
    local hr = Th.Fill(mf, Th.C.border); hr:SetHeight(1); hr:SetPoint("TOPLEFT", 0, -38); hr:SetPoint("TOPRIGHT", 0, -38)
    local M = ns.Market
    local function age(sec) return M and M.Age and M.Age(sec) or tostring(sec) end
    local V = { rows = {}, verdicts = {} }
    local function makeRow(p)
        local r = Th.Row(p, 26)
        r.icon:SetSize(20, 20)
        r.name:SetWidth(200); r.val:SetWidth(110)
        return r
    end
    local function render(r, i)
        local d = V.rows[i]
        local n, ic, q
        if M and M.Info then n, ic, q = M.Info(d.id) end
        r.icon:SetItem(ic or QMARK, q)
        r.name:SetText(n or ("#" .. d.id))
        local col = q and Th.QualityColor(q) or Th.C.text
        r.name:SetTextColor(col[1], col[2], col[3])
        d.verdict = V.verdicts[d.ref]
        r.sub:SetText(S.MineLine(d, age))
        r.val:SetText(S.StatusText(d))
        r:SetAlpha(d.status == "sold" and 0.7 or 1)
    end
    local list = P.NewList(mf, "TorporSimMyAuctionsScroll", 10, 26, makeRow, render, 0, -42, 600).fill(22, 36)
    local cancelB = Th.Button(mf, "", 170, nil, true, 26); cancelB:SetPoint("BOTTOMRIGHT", -8, 4)
    cancelB.tip = L["Cancels your next undercut auction: one per click (the game asks a click for each)"]
    local scanB = Th.Button(mf, L["Cancel scan"], 100, nil, false, 26); scanB:SetPoint("RIGHT", cancelB, "LEFT", -6, 0)
    scanB.tip = L["Searches each of your auctions' items and marks the ones to cancel: undercut, or worth reposting higher"]
    local hint = Th.Text(mf, "", Th.C.muted); hint:SetPoint("BOTTOMLEFT", 6, 12); hint:SetPoint("RIGHT", scanB, "LEFT", -10, 0); hint:SetWordWrap(false)
    function mf.Paint()
        pcall(function()
            local rows, n = S.MineModel()
            c.mineFilter = c.mineFilter or "all"
            V.rows = A.FilterAuctions(rows, c.mineFilter)
            counts:SetText(string.format(L["Auctions: %d   Undercut: %s%d|r   Listed: %s   Sold last 7 days: %d"], n.auctions, n.undercut > 0 and RED_T or "", n.undercut, coin(n.listed), n.sold7))
            filtB:SetText(L["Show: "] .. L[S.MINE_LABEL[c.mineFilter] or "All"])
            local H = ns.AH
            local st = H and H.Latest and pc(H.Latest, S.AHKey())
            local ago = type(st) == "table" and st.at and age((num(pc(_G.time)) or 0) - st.at)
            note:SetText(not ago and L["Scan the auction house to see who undercuts you"] or ago == L["now"] and L["Undercut and matched from your scan just now"]
                or string.format(L["Undercut and matched from your scan %s ago"], ago))
            local open = H and H.open
            -- F381: with a cancel scan the button walks its verdicts (one cancel per click); without, it cancels the undercut ones
            local vr, nc = {}, 0
            V.verdicts = {}
            if A.cancel and A.CancelRows then
                vr, nc = A.CancelRows()
                for _, x in ipairs(vr) do V.verdicts[x.ref] = { act = x.verdict.act, text = x.verdict.text, cost = x.cost } end
            end
            if A.cancel then cancelB:SetText(string.format(L["Cancel (%d)"], nc)); cancelB:SetEnabled((open and nc > 0) and true or false)
            else cancelB:SetText(string.format(L["Cancel Undercut (%d)"], n.undercut)); cancelB:SetEnabled((open and n.undercut > 0) and true or false) end
            scanB:SetEnabled(open and true or false)
            local mail = A.CancelledMailText and A.CancelledMailText(A.CancelledMailNow())
            hint:SetText(not open and L["Open the auction house to see and cancel your auctions"] or (#rows == 0 and L["No auctions listed"] or mail or ""))
            list.update(#V.rows)
        end)
    end
    filtB:SetScript("OnClick", function()
        local i = 1
        for j, k in ipairs(S.MINE_FILTERS) do if k == c.mineFilter then i = j end end
        c.mineFilter = S.MINE_FILTERS[i % #S.MINE_FILTERS + 1]; mf.Paint()
    end)
    scanB:SetScript("OnClick", function()
        if pc(_G.InCombatLockdown) then return end
        A.CancelScanStart(); mf.Paint()
    end)
    cancelB:SetScript("OnClick", function()
        if pc(_G.InCombatLockdown) then return end
        if A.cancel then A.CancelScanNext() else A.CancelNext(nil) end
        local C = _G.C_AuctionHouse -- the owned list again (OWNED_AUCTIONS_UPDATED repaints)
        if type(C) == "table" and C.QueryOwnedAuctions then pc(C.QueryOwnedAuctions, {}) end
        mf.Paint()
    end)
    local function paintB() mineB:SetText(mf:IsShown() and L["Sell list"] or L["My Auctions"]) end
    mineB:SetScript("OnClick", function()
        mf:SetShown(not mf:IsShown()); paintB()
        for _, w in ipairs(under or {}) do w:SetShown(not mf:IsShown()) end
        if mf:IsShown() then
            local C = _G.C_AuctionHouse
            if ns.AH and ns.AH.open and type(C) == "table" and C.QueryOwnedAuctions then pc(C.QueryOwnedAuctions, {}) end
            mf.Paint()
        end
    end)
    paintB()
    f.mine = mf
end

---------------------------------------------------------------- reminders: the bank prompt, the AH toast, the capital city
local function coinF(c) local M = ns.Market; return M and M.Coin and M.Coin(c) or tostring(c) end
function S.PaintBankPrompt()
    local X = ns.Transfer
    local fr = S.bankPrompt
    local p = X and X.SellPrompt(X.DB(), X.Me())
    local t, prog = S.BankPromptText(p, coinF)
    if not (X and X.atBank and t) then if fr then fr:Hide() end return nil end
    local Th = ns.Theme
    if not fr and Th and _G.CreateFrame then
        fr = _G.CreateFrame("Frame", nil, _G.UIParent, "BackdropTemplate"); fr:SetSize(380, 52)
        if Th.Backdrop then Th.Backdrop(fr, Th.C.panel, Th.C.gold) end
        local bf = _G.BankFrame
        if bf and bf.IsShown and bf:IsShown() then fr:SetPoint("BOTTOM", bf, "TOP", 0, 6) else fr:SetPoint("TOP", _G.UIParent, "TOP", 0, -120) end
        fr:SetFrameStrata("DIALOG")
        fr.text = Th.Text(fr, "", Th.C.gold); fr.text:SetPoint("TOPLEFT", 10, -8); fr.text:SetPoint("RIGHT", -110, 0); fr.text:SetWordWrap(true)
        fr.prog = Th.Text(fr, "", Th.C.muted); fr.prog:SetPoint("BOTTOMLEFT", 10, 8)
        fr.btn = Th.Button(fr, L["Take out"], 90, function() X.TakeOutNext(); S.PaintBankPrompt() end, true, 24); fr.btn:SetPoint("RIGHT", -10, 0)
        S.bankPrompt = fr
    end
    if not fr then return t, prog end
    fr.text:SetText(t); fr.prog:SetText(prog); fr.btn:SetShown(p.n > 0); fr:Show()
    return t, prog
end
S.city = {}

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "UI_ERROR_MESSAGE",
        "BAG_UPDATE_DELAYED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
        "ZONE_CHANGED_NEW_AREA", "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_POST_ERROR", "PLAYER_LOGIN",
        "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, a, b)
        local q, pg = S.queue, S.page
        if e == "PLAYER_LOGIN" then pcall(S.RegisterTools); return end -- Tools.lua loads after this file
        -- F378: the post scan's searches; a drop while a search is in flight belongs to the search
        local sc = S.scan
        if sc and (e == "COMMODITY_SEARCH_RESULTS_UPDATED" or e == "ITEM_SEARCH_RESULTS_UPDATED" or e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY"
            or e == "AUCTION_HOUSE_CLOSED" or (e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" and sc.inflight)) then
            local had = sc.inflight
            pcall(S.OnScanEvent, e, a)
            if had and not sc.inflight and pg and pg:IsVisible() then pcall(pg.Rescan, pg) end
            if e ~= "AUCTION_HOUSE_CLOSED" then return end
        end
        if e == "COMMODITY_SEARCH_RESULTS_UPDATED" or e == "ITEM_SEARCH_RESULTS_UPDATED" or e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then return end
        if e == "OWNED_AUCTIONS_UPDATED" then if pg and pg.mine and pg.mine:IsVisible() then pcall(pg.mine.Paint) end return end
        if e == "BANKFRAME_OPENED" or e == "BANKFRAME_CLOSED" or e == "BAG_UPDATE_DELAYED" then -- Transfer sets atBank first (its frame loads earlier)
            local C = _G.C_Timer
            if C and C.After then C.After(0.1, function() pcall(S.PaintBankPrompt) end) else pcall(S.PaintBankPrompt) end
        end
        if e == "ZONE_CHANGED_NEW_AREA" then
            local X = ns.Transfer
            local n = X and X.SellPrompt(X.DB(), X.Me()).n or 0
            if S.CityReminder(S.city, pc(_G.GetRealZoneText), n) and ns.Theme and ns.Theme.Toast then
                pcall(ns.Theme.Toast, "John", string.format(L["%d items planned to sell are in your bank: visit it while you are here"], n))
            end
            return
        end
        if e == "AUCTION_HOUSE_SHOW" then -- planned items in the bags: a toast, List Next starts with them
            local rows = S.Scan({ planned = S.Planned() })
            local t = S.AHReminderText(rows)
            if t and ns.Theme and ns.Theme.Toast then pcall(ns.Theme.Toast, "John", t) end
        end
        if e == "MERCHANT_SHOW" or e == "MERCHANT_CLOSED" then if pg and pg:IsVisible() then pcall(pg.Paint, pg) end return end
        if (e == "AUCTION_HOUSE_SHOW" or e == "AUCTION_HOUSE_CLOSED") then if pg and pg:IsVisible() then pcall(pg.Rescan, pg) end return end
        if not (q and q[1]) then return end
        if e == "AUCTION_HOUSE_AUCTION_CREATED" then S.OnResult(q, true)
        elseif e == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then S.OnResult(q, nil, nil, true)
        elseif e == "AUCTION_HOUSE_SHOW_ERROR" or e == "AUCTION_HOUSE_POST_ERROR" then S.OnResult(q, false) -- failed: never retried by itself
        elseif e == "UI_ERROR_MESSAGE" then S.OnResult(q, false, type(b) == "string" and b or (type(a) == "string" and a) or nil)
        elseif e == "BAG_UPDATE_DELAYED" then -- the item left the bags: posted (a client without AUCTION_HOUSE_AUCTION_CREATED)
            local r = q[1]
            local n = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, r.id)) or 0
            if r.before and n < r.before then S.OnResult(q, true) else return end
        end
        if pg and pg:IsVisible() then pcall(pg.Paint, pg) end
    end)
end
---------------------------------------------------------------- F040: auto-sell junk and auto-repair at a merchant
-- Clean-room spec wow-forever-cleanroom/specs/merchant-autosell-repair.md. On MERCHANT_SHOW (not with Shift held, not in combat:
-- then on PLAYER_REGEN_ENABLED while the merchant is still open): greys and the junk list are sold, 10 slots a tick 0.2 s apart,
-- each slot checked again right before the sale (same link, unlocked, merchant open); greys first, listed items last and at most
-- 12 (the buyback tab). One line reports the real money delta 1 s after the last sale. Then repair: guild funds first when on,
-- the rest from your own gold 0.5 s later if the same visit is still open. Keep rules of the Sell page win (Keep, plan/BiS,
-- class reagents, quest items, hearthstone). Junk list: Alt+right-click a bag item (chord in TorporSimCharDB.sell.chord).
S.AUTO_TICK, S.AUTO_BATCH, S.AUTO_CAP = 0.2, 10, 12
S.CHORDS = { ["alt+right"] = { "Alt", "RightButton" }, ["ctrl+right"] = { "Ctrl", "RightButton" }, ["alt+left"] = { "Alt", "LeftButton" },
    ["ctrl+alt+right"] = { "Ctrl+Alt", "RightButton" }, ["shift+alt+right"] = { "Shift+Alt", "RightButton" } }
S.CHORD_ORDER = { "alt+right", "ctrl+right", "alt+left", "ctrl+alt+right", "shift+alt+right" }
local AUTO_DEF = { sellJunk = true, repair = true, guildRepair = false, report = true }
function S.AutoDB()
    local c = cdb()
    c.junk = type(c.junk) == "table" and c.junk or {}
    c.auto = type(c.auto) == "table" and c.auto or {}
    if not S.CHORDS[c.chord or ""] then c.chord = "alt+right" end
    return c
end
function S.AutoOpt(k) local v = S.AutoDB().auto[k]; if v == nil then return AUTO_DEF[k] end return v and true or false end
function S.SetAutoOpt(k, v) if AUTO_DEF[k] ~= nil then S.AutoDB().auto[k] = v and true or false end end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function coinT(c) local Th = ns.Theme; return Th and Th.Coin and Th.Coin(c) or tostring(c) end
local function held() return pc(_G.IsShiftKeyDown) and true or false end
local function fighting() return (pc(_G.InCombatLockdown) or pc(_G.UnitAffectingCombat, "player")) and true or false end
local function after(d, fn) local C = _G.C_Timer; if C and C.After then C.After(d, fn) else fn() end end

-- every sellable bag slot: {bag, slot, id, link, grey, price (per item), count}
function S.AutoSlots()
    local out, CC = {}, _G.C_Container
    for _, b in ipairs(ns.BagIDs()) do
        for s = 1, num(pc(CC and CC.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id and not d.isLocked and not d.hasNoValue then
                local price = num(select(11, info(id))) or 0
                if price > 0 then out[#out + 1] = { bag = b, slot = s, id = id, link = d.hyperlink, grey = num(d.quality) == 0, price = price, count = num(d.stackCount) or 1 } end
            end
        end
    end
    return out
end
function S.AutoCtx()
    local c, LV = S.AutoDB(), ns.Level
    return { junk = c.junk, keep = c.keep, wanted = wantedFn(), class = LV and LV.PlayerClass and pc(LV.Real or function(f) return f() end, LV.PlayerClass) or "" }
end
-- pure: the slots to sell, greys first then the junk list (at most S.AUTO_CAP of those) -> queue, junk-list stacks left over
function S.AutoQueue(slots, ctx)
    ctx = ctx or {}
    local greys, listed = {}, {}
    for _, x in ipairs(slots or {}) do
        local why = S.Classify({ id = x.id }, { class = ctx.class, keep = ctx.keep, wanted = ctx.wanted }) -- Keep, reagents, plan, hearthstone
        local B = ns.Butler
        local bought = B and B.LearnedOf and B.LearnedOf(x.id) == "keep" -- F383: you bought it back once: John keeps it
        if why ~= "hide" and why ~= "kept" and not bought then
            if x.grey then greys[#greys + 1] = x elseif (ctx.junk or {})[x.id] then listed[#listed + 1] = x end
        end
    end
    local left = max(0, #listed - S.AUTO_CAP)
    for i = 1, min(#listed, S.AUTO_CAP) do greys[#greys + 1] = listed[i] end
    return greys, left
end
function S.AutoReport(n, earned, left)
    return string.format(L["Sold %.0f junk items for %s."], n, coinT(earned)) .. (left > 0 and (" " .. string.format(L["%.0f junk-list stacks left (buyback holds 12)."], left)) or "")
end

local A = { visit = 0, open = false }
S.auto = A
local function stillJunk(x)
    local CC = _G.C_Container
    local d = pc(CC and CC.GetContainerItemInfo, x.bag, x.slot)
    return type(d) == "table" and d.hyperlink == x.link and not d.isLocked
end
local function repair(v)
    if v ~= A.visit or not A.open or not S.AutoOpt("repair") or not pc(_G.CanMerchantRepair) then return end
    local cost = num((pc(_G.GetRepairAllCost))) or 0
    if cost <= 0 then return end
    if S.AutoOpt("guildRepair") and pc(_G.IsInGuild) and pc(_G.CanGuildBankRepair) then
        pc(_G.RepairAllItems, true)
        after(0.5, function()
            local rest = num((pc(_G.GetRepairAllCost))) or 0
            local guild = max(0, cost - rest)
            if rest > 0 and v == A.visit and A.open then
                if (num(pc(_G.GetMoney)) or 0) >= rest then pc(_G.RepairAllItems, false)
                    say(string.format(L["Repaired: guild %s, you %s."], coinT(guild), coinT(rest)))
                else say(string.format(L["Repaired: guild %s. Still needed: %s (not enough gold)."], coinT(guild), coinT(rest))) end
            elseif guild > 0 then say(string.format(L["Repaired with guild funds: %s."], coinT(guild))) end
            if guild > 0 and ns.Ledger and ns.Ledger.GuildRepair then pcall(ns.Ledger.GuildRepair, guild) end
        end)
        return
    end
    if (num(pc(_G.GetMoney)) or 0) >= cost then pc(_G.RepairAllItems, false); say(string.format(L["Repaired: %s."], coinT(cost)))
    else say(string.format(L["Repair costs %s: not enough gold, nothing repaired."], coinT(cost))) end
end
local function tick(v)
    local r = A.run
    if v ~= A.visit or not A.open or not r or r.stop then return end
    if held() or not S.AutoOpt("sellJunk") then r.stop = true end
    local CC, done = _G.C_Container, 0
    while not r.stop and r.i <= #r.q and done < S.AUTO_BATCH do
        local x = r.q[r.i]
        r.i = r.i + 1
        if stillJunk(x) then S.Own(pc, CC and CC.UseContainerItem, x.bag, x.slot); r.n = r.n + 1; done = done + 1 end
    end
    if not r.stop and r.i <= #r.q then return after(S.AUTO_TICK, function() tick(v) end) end
    after(1, function() -- the last payment lands one server round trip later
        if r.n > 0 and S.AutoOpt("report") then say(S.AutoReport(r.n, (num(pc(_G.GetMoney)) or 0) - r.money0, r.left)) end
        repair(v)
    end)
end
function S.AutoStart(v)
    if v ~= A.visit or not A.open or A.run then return end
    if fighting() then A.deferred = true; return end
    local q, left = {}, 0
    if S.AutoOpt("sellJunk") then q, left = S.AutoQueue(S.AutoSlots(), S.AutoCtx()) end
    if #q == 0 then A.run = { q = q, i = 1, n = 0, left = 0, money0 = 0, stop = true }; return repair(v) end
    A.run = { q = q, i = 1, n = 0, left = left, money0 = num(pc(_G.GetMoney)) or 0 }
    tick(v)
end
function S.OnAutoEvent(e, _, msg)
    if e == "PLAYER_LOGIN" then pcall(S.RegisterTools); return end
    if e == "MERCHANT_UPDATE" then return S.OnMerchantUpdate() end
    if e == "BAG_UPDATE_DELAYED" then
        if A.open then S.SettleHand(); S.SnapBags(); if S.strip then after(0, function() pcall(S.RestockPaint) end) end end
        return
    end
    if e == "MERCHANT_SHOW" then
        after(0.3, function() pcall(S.RestockPaint) end)
        A.visit, A.open, A.run, A.deferred, A.hand = A.visit + 1, true, nil, false, nil
        S.SnapBags(); A.bb = S.BuybackIDs()
        if held() then A.run = { q = {}, i = 1, n = 0, stop = true }; return end -- Shift: not this visit
        local v = A.visit
        after(0.2, function() S.AutoStart(v) end)
    elseif e == "MERCHANT_CLOSED" then
        if S.strip then S.strip:Hide() end
        A.open = false; A.visit = A.visit + 1
        if A.run then A.run.stop = true end
    elseif e == "UI_ERROR_MESSAGE" then
        if A.run and A.open and A.run.i <= #A.run.q then A.run.stop = true end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if A.deferred and A.open then A.deferred = false; S.AutoStart(A.visit) end
    end
end

---------------------------------------------------------------- F383: what the merchant visit teaches John
-- A hand sale (a right-click on a bag item at the open merchant that John did not start) is counted; the second one offers "Always sell?"
-- (Butler.LearnSold, never applied silently). Taking an item back from the buyback tab means keep it. Hooks are post-hooks only
-- (hooksecurefunc); nothing of the game's is replaced.
S.owning = 0
-- run fn(...) as John's own sale: the use hook below does not count it
function S.Own(fn, ...)
    S.owning = S.owning + 1
    local r = { pcall(fn, ...) }
    S.owning = S.owning - 1
    return unpack(r, 2)
end
-- what each bag slot held when the merchant opened or the bags last settled: the post-hook runs after the slot may have emptied
function S.SnapBags()
    local snap, CC = {}, _G.C_Container
    for _, b in ipairs(ns.BagIDs()) do
        for sl = 1, num(pc(CC and CC.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, sl)
            local id = type(d) == "table" and num(d.itemID)
            if id then snap[b .. ":" .. sl] = id end
        end
    end
    A.snap = snap
end
-- a right-click at the merchant is only a candidate: it counts when the next BAG_UPDATE_DELAYED finds the slot empty or holding another item
-- ("You can't sell that", a locked or no-value item leave the slot as it was)
function S.OnHandUse(bag, slot)
    if not A.open or S.owning > 0 or not (num(bag) and num(slot)) then return end
    local key = bag .. ":" .. slot
    local id = (A.snap or {})[key]
    if not id then
        local d = pc(_G.C_Container and _G.C_Container.GetContainerItemInfo, bag, slot)
        id = type(d) == "table" and num(d.itemID) or nil
    end
    if not id then return end
    A.hand = A.hand or {}
    A.hand[#A.hand + 1] = { bag = bag, slot = slot, id = id }
end
function S.SettleHand()
    local list = A.hand
    A.hand = nil
    if not (list and A.open) then return end
    local CC, B = _G.C_Container, ns.Butler
    for _, h in ipairs(list) do
        local d = pc(CC and CC.GetContainerItemInfo, h.bag, h.slot)
        local now = type(d) == "table" and num(d.itemID) or nil
        if now ~= h.id and B and B.LearnSold then
            local o = B.LearnSold(h.id)
            if o then
                say(string.format(L["You have sold %s twice by hand. John can offer to always sell it: see John's page."], tostring(select(2, info(h.id)) or ("#" .. h.id))))
                if B.page and B.page.IsVisible and B.page:IsVisible() then pcall(B.page.Refresh, B.page) end
            end
        end
    end
end
function S.HookUse()
    if S.useHooked then return true end
    local CC = _G.C_Container
    if type(_G.hooksecurefunc) ~= "function" then return false end
    if type(CC) == "table" and type(CC.UseContainerItem) == "function" then
        S.useHooked = pcall(_G.hooksecurefunc, CC, "UseContainerItem", function(bag, slot) pcall(S.OnHandUse, bag, slot) end)
    elseif type(_G.UseContainerItem) == "function" then
        S.useHooked = pcall(_G.hooksecurefunc, "UseContainerItem", function(bag, slot) pcall(S.OnHandUse, bag, slot) end)
    end
    return S.useHooked and true or false
end
-- the buyback tab as item ids, newest first (C_MerchantFrame.GetBuybackItemID: ok on Forever); empty when the API is missing
function S.BuybackIDs()
    local MF, out = _G.C_MerchantFrame, {}
    if type(MF) ~= "table" or type(MF.GetBuybackItemID) ~= "function" then return out end
    for i = 1, 12 do
        local id = num(pc(MF.GetBuybackItemID, i))
        if not id or id <= 0 then break end
        out[#out + 1] = id
    end
    return out
end
-- prev, now: buyback lists -> the ids that left the list because you took them back. A sale grows the list, and the oldest falling
-- off a full list (12) leaves it the same length: neither is a buyback.
function S.BuybackTaken(prev, now)
    prev, now = type(prev) == "table" and prev or {}, type(now) == "table" and now or {}
    if #now >= #prev then return {} end
    local left, out = {}, {}
    for _, id in ipairs(now) do left[id] = (left[id] or 0) + 1 end
    for _, id in ipairs(prev) do
        if (left[id] or 0) > 0 then left[id] = left[id] - 1 else out[#out + 1] = id end
    end
    return out
end
local function keepBack(id)
    local B = ns.Butler
    if B and B.LearnBuyback and B.LearnBuyback(id) and B.page and B.page.IsVisible and B.page:IsVisible() then pcall(B.page.Refresh, B.page) end
end
function S.OnMerchantUpdate()
    if not A.open then return end
    local now = S.BuybackIDs()
    local taken = S.BuybackTaken(A.bb, now)
    if not S.buybackHooked then for _, id in ipairs(taken) do keepBack(id) end
    elseif A.askBack then -- BuybackItem was called: only a list that really lost that item says it came back (no money or full bags: it did not)
        for _, id in ipairs(taken) do if id == A.askBack then keepBack(id); break end end
    end
    A.askBack = nil
    A.bb = now
end
-- Legacy BuybackItem(index) is unverified on Forever: hook it only when it exists (the index names the item in the list kept at the
-- last update); without it MERCHANT_UPDATE and the list diff above do the same job
function S.HookBuyback()
    if S.buybackHooked then return true end
    if type(_G.BuybackItem) ~= "function" or type(_G.hooksecurefunc) ~= "function" then return false end
    S.buybackHooked = pcall(_G.hooksecurefunc, "BuybackItem", function(index)
        pcall(function()
            if not A.open then return end
            A.askBack = (A.bb or {})[num(index)]
        end)
    end)
    return S.buybackHooked and true or false
end

-- the junk-list chord on a bag item (hooked after the game's own modified click)
function S.ChordHeld(button)
    local ch = S.CHORDS[S.AutoDB().chord]
    if not ch or button ~= ch[2] then return false end
    local want = { Shift = false, Ctrl = false, Alt = false }
    for m in ch[1]:gmatch("[^+]+") do want[m] = true end
    return (pc(_G.IsShiftKeyDown) and true or false) == want.Shift and (pc(_G.IsControlKeyDown) and true or false) == want.Ctrl
        and (pc(_G.IsAltKeyDown) and true or false) == want.Alt
end
function S.OnModifiedClick(bag, slot, button)
    if not (num(bag) and num(slot)) or not S.ChordHeld(button) then return end
    local CC = _G.C_Container
    local d = pc(CC and CC.GetContainerItemInfo, bag, slot)
    local id = type(d) == "table" and num(d.itemID)
    if not id then return end
    local c = S.AutoDB()
    if num(d.quality) == 0 then return say(L["Grey items are always sold; nothing to add."]) end
    local name = tostring(d.hyperlink or ("#" .. id))
    if c.junk[id] then c.junk[id] = nil; say(string.format(L["%s taken off your junk list."], name))
    else c.junk[id] = true; say(string.format(L["%s added to your junk list: sold at the next merchant."], name)) end
    if S.page and S.page.Paint then pcall(S.page.Paint, S.page) end
end
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "UI_ERROR_MESSAGE", "PLAYER_REGEN_ENABLED", "PLAYER_LOGIN", "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, a, b)
        local G = ns.Governor
        if G and G.Run then G.Run("Sell.auto", S.OnAutoEvent, e, a, b) else pcall(S.OnAutoEvent, e, a, b) end
    end)
    pcall(S.HookUse); pcall(S.HookBuyback)
    if type(_G.hooksecurefunc) == "function" and type(_G.HandleModifiedItemClick) == "function" then
        pcall(_G.hooksecurefunc, "HandleModifiedItemClick", function(_, loc)
            pcall(function()
                if type(loc) ~= "table" or not loc.IsBagAndSlot or not loc:IsBagAndSlot() then return end
                local b, s = loc:GetBagAndSlot()
                S.OnModifiedClick(b, s, pc(_G.GetMouseButtonClicked))
            end)
        end)
    end
end

---------------------------------------------------------------- F268 restock reminder + one-click buy
-- Spell families whose cast uses a reagent, lowest rank first. The reagent of the highest KNOWN rank is the one to carry.
-- ponytail: a short fixed list from our own notes; spell and item ids are to be confirmed in game (/tsim dump), see the evidence file
S.RESTOCK_FAMILIES = {
    priest = { { name = "Prayer of Fortitude", ranks = { { spell = 21562, item = 17028, want = 20 }, { spell = 21564, item = 17029, want = 20 } } } },
    mage = { { name = "Arcane Brilliance", ranks = { { spell = 23028, item = 17020, want = 20 } } } },
    paladin = { { name = "Greater Blessing of Kings", ranks = { { spell = 25898, item = 21177, want = 20 } } } },
    shaman = { { name = "Reincarnation", ranks = { { spell = 20608, item = 17030, want = 5 } } } },
}
S.RESTOCK_WANT_MAX = 1000
local function rdb()
    local c = cdb()
    c.restock = type(c.restock) == "table" and c.restock or {}
    return c.restock
end
-- Class reagents come first in the list and win the dedupe: an item that is both a class reagent and on the own list keeps the class amount.
-- pure. ctx = { class, known(spellID) -> bool, own = {[itemID] = wanted}, resting (nil = true), ammo = { id =, want = } }
-- -> { { id, want, why = "class" | "own" | "ammo" } }. Away from a rested area only ammo (opt-in) is wanted.
function S.RestockWanted(ctx)
    local out, seen = {}, {}
    local resting = ctx.resting ~= false
    local function add(id, want, why) if id and want and want > 0 and not seen[id] then seen[id] = true; out[#out + 1] = { id = id, want = want, why = why } end end
    if resting then
        for _, fam in ipairs(S.RESTOCK_FAMILIES[ctx.class or ""] or {}) do
            local best
            for _, r in ipairs(fam.ranks) do if ctx.known and ctx.known(r.spell) then best = r end end
            if best then add(best.item, best.want, "class") end
        end
        local ids = {}
        for id in pairs(ctx.own or {}) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do add(id, num(ctx.own[id]), "own") end
    end
    if ctx.ammo and ctx.ammo.id and ctx.ammo.id > 0 then add(ctx.ammo.id, num(ctx.ammo.want), "ammo") end
    return out
end
-- pure: wanted list + count(id) -> the ones that are short, with how many
function S.RestockShort(wanted, count)
    local out = {}
    for _, w in ipairs(wanted) do
        local have = num(count(w.id)) or 0
        if have < w.want then out[#out + 1] = { id = w.id, short = w.want - have, why = w.why } end
    end
    return out
end
-- pure: short = { {id, short} }; rows = the merchant's { index, id, price (per bundle), bundle, maxStack, extended };
-- -> purchases in order { index, id, qty (items), cost }, each at most one stack, bundles rounded up, never past money - floor
function S.RestockPlan(short, rows, money, floor_)
    local out, budget = {}, (num(money) or 0) - (num(floor_) or 0)
    for _, sh in ipairs(short) do
        local row
        for _, r in ipairs(rows) do if r.id == sh.id and not r.extended then row = r; break end end
        if row then
            local bundle = max(1, floor(num(row.bundle) or 1))
            local perBuy = max(1, floor(max(1, num(row.maxStack) or 1) / bundle)) -- bundles in one purchase
            local left = math.ceil(sh.short / bundle) -- bundles still wanted
            local price = num(row.price) or 0
            while left > 0 do
                local n = min(left, perBuy)
                local trimmed = false
                if price > 0 and n * price > budget then n = floor(budget / price); trimmed = true end
                if n <= 0 then return out end
                out[#out + 1] = { index = row.index, id = row.id, qty = n * bundle, cost = n * price }
                budget = budget - n * price
                left = left - n
                if trimmed then return out end -- the floor ended the list
            end
        end
    end
    return out
end
S.RESTOCK_LOCK, S.RESTOCK_PENDING, S.RESTOCK_OWN_MAX = 0.6, 3, 50
S.restockPend = {}
local function nowT() local g = _G.GetTime; return type(g) == "function" and num(g()) or os.time() end
-- purchases made but not yet in the bags / money (both lag the server): pending ones expire after RESTOCK_PENDING seconds
local function livePend(now)
    local keep = {}
    for _, x in ipairs(S.restockPend) do if now - x.t < S.RESTOCK_PENDING then keep[#keep + 1] = x end end
    S.restockPend = keep
    return keep
end
function S.RestockPendingCost(now) local c = 0; for _, x in ipairs(livePend(now or nowT())) do c = c + x.cost end return c end
-- as the bags show a purchase, take it off the pending list (the real count already holds it, so it must not be taken off twice)
function S.RestockReconcile(count, now)
    local keep = {}
    for _, x in ipairs(livePend(now or nowT())) do
        local c = num(count(x.id)) or x.base
        local gained = max(0, c - x.base)
        x.base = max(x.base, c)
        x.qty = x.qty - gained
        if x.qty > 0 then keep[#keep + 1] = x end
    end
    S.restockPend = keep
end
function S.RestockPendingShort(short, now, count)
    if count then S.RestockReconcile(count, now) end
    local pend, out = livePend(now or nowT()), {}
    for _, sh in ipairs(short) do
        local left = sh.short
        for _, x in ipairs(pend) do if x.id == sh.id then left = left - x.qty end end
        if left > 0 then out[#out + 1] = { id = sh.id, short = left, why = sh.why } end
    end
    return out
end
-- the player's own list is only bought from once the player has set a gold floor (a list John could fill must not drain gold)
function S.RestockGate(short, floor_)
    local out = {}
    for _, sh in ipairs(short) do if sh.why ~= "own" or (num(floor_) or 0) > 0 then out[#out + 1] = sh end end
    return out
end
-- the gold floor, in copper (the one reader); the ammo amount; both set only by the player (/tsim restock), never by John
function S.RestockFloor() return max(0, num(cdb().restockFloor) or 0) end
function S.RestockSlash(msg)
    local k, v = tostring(msg or ""):match("^%s*(%a+)%s*(%S*)")
    local n = num(v)
    if k == "floor" and n and n >= 0 then
        n = min(n, 1e7)
        cdb().restockFloor = floor(n * 10000)
        return string.format(L["Restock gold floor: %.2f gold (own-list items are bought only with a floor)."], n)
    elseif k == "ammo" and n and n >= 0 then
        cdb().restockAmmo = n > 0 and floor(min(n, 10000)) or nil
        return n > 0 and string.format(L["Restock ammo: keep %.0f."], min(n, 10000)) or L["Restock ammo: off."]
    end
    return L["Usage: /tsim restock floor <gold> | ammo <count>"]
end
-- ONE BuyMerchantItem for the first purchase of the plan. Only from the player's click; never loops (one buy per hardware click).
-- env = { merchant, combat, money } override the live reads (tests). -> true | false
function S.RestockBuy(plan, env)
    env = env or {}
    local merchant = env.merchant; if merchant == nil then merchant = S.MerchantOpen() end
    local combat = env.combat; if combat == nil then combat = fighting() end
    local money = env.money; if money == nil then money = num(pc(_G.GetMoney)) or 0 end
    local now = env.now or nowT()
    local floor_ = env.floor; if floor_ == nil then floor_ = S.RestockFloor() end
    local p = plan and plan[1]
    if not p or not merchant or combat or type(_G.BuyMerchantItem) ~= "function" then return false end
    if S.restockLock and now < S.restockLock then return false end -- a second click before the first one lands buys nothing
    if money - S.RestockPendingCost(now) - p.cost < floor_ or p.cost > money then return false end
    S.restockLock = now + S.RESTOCK_LOCK
    pc(_G.BuyMerchantItem, p.index, p.qty)
    S.restockSpent = (S.restockSpent or 0) + p.cost -- what the purchase cost, GetMoney lags
    S.restockBought = (S.restockBought or 0) + p.qty
    local CP = ns.Compat
    local base = env.count and num(env.count(p.id)) or (CP and CP.ItemCount and num(CP.ItemCount(p.id))) or 0
    -- the new entry's base sits above what earlier pending purchases of this item will add, so one landed purchase clears only one entry.
    -- (base only follows the count up, never down: a count that drops while purchases are pending keeps the old base.)
    for _, x in ipairs(livePend(now)) do if x.id == p.id then base = base + x.qty end end
    S.restockPend[#S.restockPend + 1] = { id = p.id, qty = p.qty, cost = p.cost, t = now, base = base }
    after(S.RESTOCK_PENDING + 0.1, function() pcall(S.RestockPaint) end) -- no event fires when the pending window ends
    return true
end

-- live reads
function S.RestockCtx()
    local LV, ctx = ns.Level, { own = rdb() }
    ctx.class = LV and LV.PlayerClass and pc(LV.PlayerClass) or ""
    ctx.known = function(id) local B = _G.C_SpellBook; return (B and pc(B.IsSpellKnown, id)) or pc(_G.IsPlayerSpell, id) or false end
    local r = pc(_G.IsResting)
    ctx.resting = (r == nil) or (r and true or false)
    local c = cdb()
    local ammo = c.restockAmmo and num(c.restockAmmo)
    local aid = ammo and num(pc(_G.GetInventoryItemID, "player", 0)) -- Forever: an empty ammo slot gives 0, not nil
    if aid and aid > 0 then ctx.ammo = { id = aid, want = ammo } end
    return ctx
end
function S.RestockShortNow()
    local CP = ns.Compat
    local function count(id) return CP and CP.ItemCount and CP.ItemCount(id) or 0 end
    return S.RestockPendingShort(S.RestockShort(S.RestockWanted(S.RestockCtx()), count), nil, count)
end
function S.RestockRows()
    local CP, out = ns.Compat, {}
    if not S.MerchantOpen() or not CP then return out end
    for i = 1, num(pc(_G.GetMerchantNumItems)) or 0 do
        local link = pc(_G.GetMerchantItemLink, i)
        local id = type(link) == "string" and num(link:match("item:(%d+)"))
        local _, _, price, qty, avail, buyable, _, ext = CP.MerchantItemInfo(i)
        if id and buyable ~= false and avail ~= 0 then
            out[#out + 1] = { index = i, id = id, price = num(price) or 0, bundle = num(qty) or 1, maxStack = num(pc(_G.GetMerchantItemMaxStack, i)) or 1, extended = ext and true or false }
        end
    end
    return out
end
function S.RestockPlanNow()
    local fl = S.RestockFloor()
    return S.RestockPlan(S.RestockGate(S.RestockShortNow(), fl), S.RestockRows(), (num(pc(_G.GetMoney)) or 0) - S.RestockPendingCost(), fl)
end
function S.PreparedPlan()
    local plan = S.RestockPlanNow()
    local CP = ns.Compat
    for _, p in ipairs(plan) do p.name = CP and CP.ItemInfo and (CP.ItemInfo(p.id)) or nil end
    return plan
end
function S.RestockLine(short)
    if #short == 0 then return nil end
    return string.format(L["Restock: %.0f item types short."], #short)
end

-- the merchant strip: one small bar on the vendor window (no new window); the button buys one purchase per click
function S.RestockStrip()
    local MF = _G.MerchantFrame
    if S.strip or not MF or not _G.CreateFrame or fighting() then return S.strip end
    local f = pc(_G.CreateFrame, "Frame", nil, MF)
    if not f then return nil end
    f:SetSize(240, 46); f:SetPoint("TOPLEFT", MF, "BOTTOMLEFT", 8, 2)
    f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(18, 18); f.icon:SetPoint("LEFT", 2, 0)
    f.btn = pc(_G.CreateFrame, "Button", nil, f, "UIPanelButtonTemplate")
    if not f.btn then return nil end
    f.btn:SetSize(190, 20); f.btn:SetPoint("LEFT", f.icon, "RIGHT", 4, 0)
    f.btn:RegisterForClicks("LeftButtonUp")
    f.btn:SetScript("OnClick", function()
        local plan = S.RestockPlanNow()
        local p = plan[1]
        if S.RestockBuy(plan) then
            say(string.format(L["Bought %.0f x item %.0f for %s."], p.qty, p.id, coinT(p.cost)))
            after(0.6, function() pcall(S.RestockPaint) end)
        end
    end)
    S.strip = f
    return f
end
function S.RestockPaint()
    local f = S.RestockStrip()
    if not f then return end
    pcall(S.VendorTab)
    local open = S.MerchantOpen()
    if S.tabBtn then if open then S.tabBtn:Show() else S.tabBtn:Hide() end end
    local short = S.RestockShortNow()
    local q = open and S.VendorQueue() or {}
    if (#short == 0 and #q == 0) or not open or not S.VendorTabShown() then f:Hide(); return end
    local CP, p = ns.Compat, S.RestockPlanNow()[1]
    if #short > 0 then
        f.icon:SetTexture(CP and CP.ItemIcon and CP.ItemIcon((p or short[1]).id) or nil)
        f.btn:SetText(p and string.format(L["Restock: buy %.0f (%s)"], p.qty, coinT(p.cost)) or (S.RestockLine(short) or ""))
        if p then f.btn:Enable() else f.btn:Disable() end
        f.btn:Show(); f.icon:Show()
    else f.btn:Hide(); f.icon:Hide() end
    local sb = S.VendorSellButton(f)
    if sb then
        sb:ClearAllPoints()
        if #short > 0 then sb:SetPoint("TOPLEFT", f.btn, "BOTTOMLEFT", 0, -2) else sb:SetPoint("TOPLEFT", f, "TOPLEFT", 26, -2) end
        if #q > 0 then
            sb:SetText(string.format(L["Sell junk: %.0f stacks"], #q)); sb:Enable()
            if f.sellIcon then f.sellIcon:SetTexture(CP and CP.ItemIcon and CP.ItemIcon(q[1].id) or nil); f.sellIcon:Show() end
            sb:Show()
        else sb:Hide(); if f.sellIcon then f.sellIcon:Hide() end end
    end
    f:Show()
end


-- F310 merchant tab: the sell strip folded into the vendor window as a tab (no new window). The tab button sits on MerchantFrame;
-- the panel holds the restock button (F268) and "Sell junk". Blizzard's vendor frame is never hidden: the tab only shows or collapses
-- our panel ("toggle back" = collapse it; saved per account). The sell click: the first click of a visit is ONE test sale; once its
-- money has landed, 12 stacks per click (the buyback tab holds 12). Every slot is judged again right before it is sold; the batch
-- stops at once when the vendor closes or combat starts. Sales John prepared are the player's click but never feed learning.
S.VENDOR_BATCH = 12
S.vendor = { visit = -1, tested = false, byHand = 0 }
local function vdb()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.sell) ~= "table" then _G.TorporSimDB.sell = {} end
    return _G.TorporSimDB.sell
end
function S.VendorTabShown() return vdb().tabHidden ~= true end
function S.SetVendorTab(v)
    vdb().tabHidden = (not v) or nil
    if S.strip then if v and S.MerchantOpen() then pcall(S.RestockPaint) else pcall(S.strip.Hide, S.strip) end end
    if S.tabBtn and S.tabBtn.SetText then pcall(S.tabBtn.SetText, S.tabBtn, v and L["Hide TorporSim"] or L["TorporSim"]) end
end
local function vendorJudged(x)
    if not stillJunk(x) then return false end
    local ctx = S.AutoCtx()
    local why = S.Classify({ id = x.id }, { class = ctx.class, keep = ctx.keep, wanted = ctx.wanted })
    return why ~= "hide" and why ~= "kept" and (x.grey or (ctx.junk or {})[x.id]) and true or false
end
function S.VendorQueue() return (S.AutoQueue(S.AutoSlots(), S.AutoCtx())) end
function S.VendorStatus()
    local V = S.vendor
    return { open = S.MerchantOpen(), waiting = S.MerchantOpen() and #S.VendorQueue() or 0, tested = V.visit == A.visit and V.tested or false, tab = S.VendorTabShown() }
end
-- one click: -> stacks sold. source "john" = prepared by John (the player still clicked): not counted as the player's own sales
function S.VendorSell(source)
    local V = S.vendor
    if V.visit ~= A.visit then V.visit, V.tested, V.pending = A.visit, false, nil end
    if not S.MerchantOpen() or fighting() then return 0 end
    local money = num(pc(_G.GetMoney)) or 0
    if V.pending then -- the test sale of this visit: did it pay?
        if money > V.pending then V.tested = true end
        V.pending = nil
    end
    local q = S.VendorQueue()
    local n, CC = V.tested and S.VENDOR_BATCH or 1, _G.C_Container
    local sold = 0
    for _, x in ipairs(q) do
        if sold >= n or fighting() or not S.MerchantOpen() then break end
        if vendorJudged(x) then pc(CC and CC.UseContainerItem, x.bag, x.slot); sold = sold + 1 end
    end
    if sold > 0 and not V.tested then V.pending = money end
    if sold > 0 and source ~= "john" then V.byHand = V.byHand + sold end
    return sold
end
function S.VendorTab()
    local MF = _G.MerchantFrame
    if S.tabBtn or not MF or not _G.CreateFrame or fighting() then return S.tabBtn end
    local b = pc(_G.CreateFrame, "Button", nil, MF, "UIPanelButtonTemplate")
    if not b then return nil end
    b:SetSize(110, 22); b:SetPoint("TOPRIGHT", MF, "BOTTOMRIGHT", -8, 2)
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnClick", function() S.SetVendorTab(not S.VendorTabShown()) end)
    S.tabBtn = b
    b:SetText(S.VendorTabShown() and L["Hide TorporSim"] or L["TorporSim"])
    return b
end
function S.VendorSellButton(f)
    if f.sellBtn or not _G.CreateFrame then return f.sellBtn end
    local b = pc(_G.CreateFrame, "Button", nil, f, "UIPanelButtonTemplate")
    if not b then return nil end
    b:SetSize(190, 20); b:SetPoint("TOPLEFT", f.btn, "BOTTOMLEFT", 0, -2)
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnClick", function() S.VendorSell("player"); after(0.6, function() pcall(S.RestockPaint) end) end)
    f.sellIcon = f:CreateTexture(nil, "ARTWORK"); f.sellIcon:SetSize(18, 18); f.sellIcon:SetPoint("RIGHT", b, "LEFT", -4, 0)
    f.sellBtn = b
    return b
end

-- John tools (F300): reads and the own list are safe; the buy is only a prepared button the player clicks
function S.RegisterVendorTools()
    local TL = ns.Tools
    if not TL or S.toolsDone then return end
    S.toolsDone = true
    TL.Register("sell.vendor_status", { kind = "read", desc = "Vendor open, junk stacks waiting to sell, whether this visit's test sale passed, tab shown (no gold)",
        returns = "{ open, waiting, tested, tab }", run = function() return S.VendorStatus() end })
    TL.Register("sell.vendor_tab", { kind = "action", desc = "Show or collapse TorporSim's tab on the vendor window",
        args = { show = { type = "boolean", req = true } }, returns = "true", run = function(a) S.SetVendorTab(a.show and true or false); return true end })
    TL.Register("sell.vendor_sell", { kind = "prepare", desc = "Prepare a button that sells the next junk stacks at the open vendor (one test sale first, then 12 per click)",
        returns = "{ prepared = label }",
        run = function()
            if not S.MerchantOpen() then error("no vendor open", 0) end
            local n = #S.VendorQueue()
            if n == 0 then error("nothing to sell", 0) end
            return { label = string.format("Sell %.0f junk stacks", math.min(n, S.vendor.tested and S.VENDOR_BATCH or 1)), click = function() S.VendorSell("john") end }
        end })
    TL.Register("sell.restock_list", { kind = "read", desc = "What the player is short of for restocking: item ids and missing counts (no gold)",
        returns = "{ { item, short, why } }",
        run = function()
            local out = {}
            for _, x in ipairs(S.RestockShortNow()) do out[#out + 1] = { item = x.id, short = x.short, why = x.why } end
            return out
        end })
    TL.Register("sell.restock_set", { kind = "action", desc = "Set how many of an item the player wants to carry (0 removes it from the restock list)",
        args = { item = { type = "id", req = true }, wanted = { type = "number", req = true, min = 0, max = S.RESTOCK_WANT_MAX } }, returns = "true",
        run = function(a)
            local t, w = rdb(), floor(a.wanted)
            if w > 0 and t[a.item] == nil then
                local n = 0
                for _ in pairs(t) do n = n + 1 end
                if n >= S.RESTOCK_OWN_MAX then error("restock list is full", 0) end
            end
            t[a.item] = w > 0 and w or nil
            return true
        end })
    TL.Register("sell.restock_buy", { kind = "prepare", desc = "Prepare a button that buys the next restock purchase at the open vendor (one purchase per click)",
        returns = "{ prepared = label }",
        run = function()
            if not S.MerchantOpen() and not (S.restockEnv and S.restockEnv.merchant) then error("no vendor open", 0) end
            local p = S.PreparedPlan()[1]
            if not p then error("nothing to buy", 0) end
            local CP = ns.Compat
            local name = p.name or (CP and CP.ItemInfo and (CP.ItemInfo(p.id))) or ("item " .. p.id)
            -- the label names item and count only: the result goes to the server, so no gold in it
            return { label = string.format("Buy %.0f x %s", p.qty, tostring(name)), click = function()
                local now = S.PreparedPlan()
                local q = now[1]
                if not q or q.id ~= p.id or q.qty ~= p.qty then return end -- the plan moved since the button was made
                S.RestockBuy(now, S.restockEnv)
            end }
        end })
end

local UIx = ns.UI
if UIx and UIx.Slash then
    local old = UIx.Slash
    UIx.Slash = function(msg)
        if tostring(msg or ""):match("^%s*(%S*)"):lower() == "restock" then return say(S.RestockSlash((tostring(msg):gsub("^%s*%S+", "", 1)))) end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UIx.Slash end
end

local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("sell", L["Sell"], function(pane) pg = S.Build(pane); if pg then pg:Rescan() end end, function() if pg then pg:Rescan() end end)
end
