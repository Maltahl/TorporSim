-- TorporSim: bank alt builder (F421, owner 2026-12-11). Plan the bank / AH / mailbox alt: the parking spot (shortest walking loop bank ->
-- AH -> mailbox -> bank per city, from MapData coordinates), a bag and bank-slot purchase plan per budget tier (1/10/25/50/100 gold),
-- a shopping list with where to buy each item, a "craft it cheaper" hint, best professions and a race/class hint.
-- Owner-only: everything here is computed locally from MapData and our own price data; nothing is sent (no Comm), no alt names are used.
-- Pure planner functions first (BA.Plan, BA.Shopping, BA.CraftHints, BA.Rank, BA.Professions, BA.Suggest), then thin adapters:
--   BA.AddShopping -> Shop.AddItem (F296 list), BA.AddCrafts -> Queue.Add (craft queue), BA.PinStop -> Pin.Request("route") (F048),
--   John tools (F300), and one Market tab "Bank alt". No new window.
-- OWNER VERIFY (BA.VERIFY): bag item ids, slot counts, vendor prices and recipes; bank slot costs (client or server side); city sizes in
-- yards and the detour factor (there is no city nav graph in this build: straight line x detour); run speed. All are plain tables below.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local BA = {}
ns.BankAlt = BA

local floor, sqrt, max = math.floor, math.sqrt, math.max
local G = 10000 -- copper per gold
BA.TIERS = { 1 * G, 10 * G, 25 * G, 50 * G, 100 * G }
BA.BASE_SLOTS = 44 -- 16 backpack + 28 bank (owner verify: Forever bank tabs)
BA.BAG_SLOTS = 4 -- bag slots on the character; every bought bank slot adds one more bag
BA.SPEED = 7 -- yards per second on foot
BA.VERIFY = { bags = true, bankCosts = true, walk = true, speed = true, professions = true, race = true }

-- bag slots one may buy in the bank, copper each, in order (classic: 10s 1g 10g 25g 50g 100g). OWNER VERIFY (client data or server side).
BA.BANK_COSTS = { 1000, 10000, 100000, 250000, 500000, 1000000 }
-- bags: vendor = vendor price in copper (nil: not sold), ah = may be bought on the AH, craft = tailoring recipe (spell, reagents {{id, qty}}).
-- Ids, slots, prices and recipes are OWNER VERIFY.
BA.BAGS = {
    { id = 4496, name = "Small Brown Pouch", slots = 6, vendor = 100 },
    { id = 4497, name = "Heavy Brown Bag", slots = 8, vendor = 1500 },
    { id = 4498, name = "Brown Leather Satchel", slots = 10, vendor = 7500 },
    { id = 4238, name = "Linen Bag", slots = 6, ah = true, craft = { spell = 3755, prof = "Tailoring", reagents = { { 2589, 6 } } } },
    { id = 4240, name = "Woolen Bag", slots = 8, ah = true, craft = { spell = 3757, prof = "Tailoring", reagents = { { 2997, 3 }, { 2320, 2 } } } },
    { id = 4243, name = "Silk Bag", slots = 10, ah = true, craft = { spell = 3813, prof = "Tailoring", reagents = { { 4305, 4 }, { 2321, 2 } } } },
    { id = 4245, name = "Mageweave Bag", slots = 12, ah = true, craft = { spell = 6686, prof = "Tailoring", reagents = { { 4339, 5 }, { 4291, 2 } } } },
    { id = 14046, name = "Runecloth Bag", slots = 14, ah = true, craft = { spell = 18405, prof = "Tailoring", reagents = { { 14048, 5 }, { 14341, 2 } } } },
}

-- Parking candidates: MapData zone -> yards across the map (OWNER VERIFY), detour (walls and stairs: straight line x this), neutral AH towns,
-- map = uiMapID for the pin (OWNER VERIFY), town = what the player calls it.
BA.CITIES = {
    ["Stormwind City"] = { yards = 1700, detour = 1.3, map = 1453 },
    ["Ironforge"] = { yards = 790, detour = 1.3, map = 1455 },
    ["Darnassus"] = { yards = 1100, detour = 1.3, map = 1457 },
    ["Orgrimmar"] = { yards = 1740, detour = 1.3, map = 1454 },
    ["Undercity"] = { yards = 960, detour = 1.3, map = 1458 },
    ["Thunder Bluff"] = { yards = 1250, detour = 1.3, map = 1456 },
    ["Tanaris"] = { yards = 4600, detour = 1.2, map = 1446, neutral = true, town = "Gadgetzan" },
    ["Stranglethorn Vale"] = { yards = 4200, detour = 1.2, map = 1434, neutral = true, town = "Booty Bay" },
    ["Winterspring"] = { yards = 4300, detour = 1.2, map = 1452, neutral = true, town = "Everlook" },
}
-- the capital a race starts near (race hint) and whether the class gets a perk later
BA.RACES = {
    Alliance = { { race = "Human", city = "Stormwind City" }, { race = "Dwarf", city = "Ironforge" }, { race = "Gnome", city = "Ironforge" }, { race = "Night Elf", city = "Darnassus" } },
    Horde = { { race = "Orc", city = "Orgrimmar" }, { race = "Troll", city = "Orgrimmar" }, { race = "Undead", city = "Undercity" }, { race = "Tauren", city = "Thunder Bluff" } },
}
BA.CLASS_NOTES = {
    { class = "MAGE", note = "Mage portal to your capital at a higher level (marked: needs levelling); at level 1 the hearthstone does the job" },
    { class = "DRUID", note = "Teleport to Moonglade at a higher level (needs levelling)" },
    { class = "WARLOCK", note = "Summons at a higher level (needs levelling); soul shard bag is no use for a bank alt" },
    { class = "ROGUE", note = "Nothing for storage; Sprint helps the walking loop only a little" },
}
-- professions: base score (value for a level 1 bank alt), needsLevel (skill-ups need character levels), note. OWNER VERIFY (ranking, not data).
BA.PROFS = {
    { prof = "Enchanting", base = 90, needsLevel = false, note = "No character level needed: disenchant greens and sell the mats or enchants" },
    { prof = "Tailoring", base = 60, needsLevel = true, note = "Make your own bags (see the craft hint); needs levelling for the higher cloths" },
    { prof = "Alchemy", base = 35, needsLevel = true, note = "Potions sell, but herbs need levels" },
    { prof = "Leatherworking", base = 30, needsLevel = true, note = "Leather bags and armor kits; skill-ups cost leather" },
    { prof = "Engineering", base = 25, needsLevel = true, note = "Gadgets sell slowly; needs levelling" },
    { prof = "Cooking", base = 12, needsLevel = false, note = "Cheap skill-ups, small profit" },
    { prof = "First Aid", base = 8, needsLevel = false, note = "No profit, cheap" },
    { prof = "Herbalism", base = 4, needsLevel = true, note = "Gathering is no use at level 1: nodes need levels to reach" },
    { prof = "Mining", base = 4, needsLevel = true, note = "Gathering is no use at level 1" },
    { prof = "Skinning", base = 3, needsLevel = true, note = "Gathering is no use at level 1" },
}

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function pos(v) v = num(v); if v and v > 0 then return v end end -- a price <= 0 or NaN is no price
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function coin(c)
    c = floor((num(c) or 0) + 0.5)
    local g, s, k = floor(c / G), floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = string.format("%.0fg", g) end
    if s > 0 then t[#t + 1] = string.format("%.0fs", s) end
    if k > 0 or #t == 0 then t[#t + 1] = string.format("%.0fc", k) end
    return table.concat(t, " ")
end
BA.Coin = coin

---------------------------------------------------------------- the tier planner (pure)
-- unit cost of a bag and where to get it: vendor, ah, or craft (only when o.tailor); o.price(id) = AH copper | nil
local function craftCost(b, price)
    if not (b.craft and price) then return nil end
    local sum = 0
    for _, r in ipairs(b.craft.reagents) do
        local p = pos(price(r[1]))
        if not p then return nil end
        sum = sum + p * r[2]
    end
    return sum
end
local function source(b, o)
    local best, where
    if pos(b.vendor) then best, where = b.vendor, "vendor" end
    local ah = b.ah and o.price and pos(o.price(b.id))
    if ah and (not best or ah < best) then best, where = ah, "ah" end
    if o.tailor then
        local c = craftCost(b, o.price)
        if c and (not best or c < best) then best, where = c, "craft" end
    end
    return best, where
end
-- non dominated (cost, slots) points for j bags: sorted by cost, slots strictly rising
local function prune(pts)
    table.sort(pts, function(a, b) if a.cost ~= b.cost then return a.cost < b.cost end return a.slots > b.slots end)
    local out, top = {}, -1
    for _, p in ipairs(pts) do if p.slots > top then out[#out + 1] = p; top = p.slots end end
    return out
end
-- budget in copper -> plan { budget, cost, slots, bagSlots, bankSlots, bags, bankBuys, bankCost, lines = { {id, name, slots, qty, unit, where} } }
-- o: price(id) (AH copper), ownedBank (bank bag slots you already have), tailor (craft bags yourself)
function BA.Plan(budget, o)
    o = o or {}
    budget = num(budget) or 0
    local owned = max(0, floor(num(o.ownedBank) or 0))
    local types = {}
    for _, b in ipairs(BA.BAGS) do
        local c, where = source(b, o)
        if c and c <= budget then types[#types + 1] = { bag = b, cost = c, where = where } end
    end
    local best = { cost = 0, slots = 0, pick = {}, k = 0, bankCost = 0 }
    local bankCost = 0
    local maxK = max(0, #BA.BANK_COSTS - owned)
    for k = 0, maxK do
        if k > 0 then bankCost = bankCost + BA.BANK_COSTS[owned + k] end
        if bankCost > budget then break end
        local rem, n = budget - bankCost, BA.BAG_SLOTS + owned + k
        local frontier = { { { cost = 0, slots = 0, pick = {} } } }
        local pick -- best over every bag count
        for j = 1, n do
            local nxt = {}
            for _, p in ipairs(frontier[j - 1 + 1]) do
                for ti, t in ipairs(types) do
                    local c = p.cost + t.cost
                    if c <= rem then
                        local pk = {}
                        for i, v in pairs(p.pick) do pk[i] = v end
                        pk[ti] = (pk[ti] or 0) + 1
                        nxt[#nxt + 1] = { cost = c, slots = p.slots + t.bag.slots, pick = pk }
                    end
                end
            end
            frontier[j + 1] = prune(nxt)
            if #frontier[j + 1] == 0 then break end
        end
        for _, fr in ipairs(frontier) do
            for _, p in ipairs(fr) do
                local total = p.slots
                if not pick or total > pick.slots or (total == pick.slots and p.cost < pick.cost) then pick = p end
            end
        end
        pick = pick or { cost = 0, slots = 0, pick = {} }
        if pick.slots > best.slots or (pick.slots == best.slots and pick.cost + bankCost < best.cost + best.bankCost) then
            best = { cost = pick.cost, slots = pick.slots, pick = pick.pick, k = k, bankCost = bankCost }
        end
    end
    local lines, nb = {}, 0
    for ti, qty in pairs(best.pick) do
        local t = types[ti]
        local ln = { id = t.bag.id, name = t.bag.name, slots = t.bag.slots, qty = qty, unit = t.cost, where = t.where, total = t.cost * qty }
        if t.where == "craft" then
            ln.reagents = {}
            for _, r in ipairs(t.bag.craft.reagents) do ln.reagents[#ln.reagents + 1] = { id = r[1], qty = r[2], unit = num(o.price(r[1])) or 0 } end
        end
        lines[#lines + 1] = ln
        nb = nb + qty
    end
    table.sort(lines, function(a, b) if a.slots ~= b.slots then return a.slots > b.slots end return a.id < b.id end)
    return { budget = budget, cost = best.cost + best.bankCost, slots = BA.BASE_SLOTS + best.slots, bagSlots = best.slots, bankSlots = 0,
        bags = nb, bankBuys = best.k, bankCost = best.bankCost, lines = lines, owned = owned }
end

-- Buffed Bag Slot ROI: copper per slot for every way of gaining a storage slot, cheapest first. No new numbers:
-- bag prices come from BA.BAGS (vendor/AH/craft via source()), bank slots from BA.BANK_COSTS.
-- o: price(id) (AH copper), tailor (craft bags yourself), ownedBank (bank bag slots already owned).
-- rows = { { name, slots, cost, where, perSlot, kind } } sorted by perSlot, then cost, then name.
function BA.Roi(o)
    o = o or {}
    local out = {}
    for _, b in ipairs(BA.BAGS) do
        local c, where = source(b, o)
        if c and c > 0 then
            out[#out + 1] = { name = b.name, slots = b.slots, cost = c, where = where, perSlot = floor(c / b.slots + 0.5), kind = "bag" }
        end
    end
    local owned = max(0, floor(num(o.ownedBank) or 0))
    local left = #BA.BANK_COSTS - owned
    for i = owned + 1, #BA.BANK_COSTS do
        local c = BA.BANK_COSTS[i]
        out[#out + 1] = { name = ("bank slot %d of %d"):format(i - owned, left), slots = 1, cost = c, where = "bank", perSlot = c, kind = "bank" }
    end
    table.sort(out, function(a, b)
        if a.perSlot ~= b.perSlot then return a.perSlot < b.perSlot end
        if a.cost ~= b.cost then return a.cost < b.cost end
        return tostring(a.name) < tostring(b.name)
    end)
    return out
end

local function bagById(id) for _, b in ipairs(BA.BAGS) do if b.id == id then return b end end end

-- craft-cheaper hint for bought lines whose bag a tailor can make for less: { id, name, qty, buy, craft, save, spell, prof }
function BA.CraftHints(plan, o)
    o = o or {}
    local out = {}
    for _, l in ipairs(plan.lines) do
        local b = bagById(l.id)
        local c = b and l.where ~= "craft" and craftCost(b, o.price)
        if c and c < l.unit then
            out[#out + 1] = { id = l.id, name = l.name, qty = l.qty, buy = l.unit, craft = c, save = (l.unit - c) * l.qty, spell = b.craft.spell, prof = b.craft.prof }
        end
    end
    return out
end

-- shopping list: one row per item to buy (a crafted bag becomes its reagents, bought on the AH); -> { rows = { {id, name, qty, unit, total, where} }, total, slots }
function BA.Shopping(plan)
    local rows, byId, total = {}, {}, 0
    local function add(id, name, qty, unit, where)
        local r = byId[id .. where]
        if not r then r = { id = id, name = name, qty = 0, unit = unit, where = where }; byId[id .. where] = r; rows[#rows + 1] = r end
        r.qty = r.qty + qty
        r.total = r.unit * r.qty
        total = total + unit * qty
    end
    for _, l in ipairs(plan.lines) do
        local b = bagById(l.id)
        if l.where == "craft" and b then
            for _, r in ipairs(l.reagents or {}) do add(r.id, L["Reagent for"] .. " " .. l.name, r.qty * l.qty, r.unit, "ah") end
        else
            add(l.id, l.name, l.qty, l.unit, l.where)
        end
    end
    table.sort(rows, function(a, b) if a.where ~= b.where then return a.where < b.where end return a.id < b.id end)
    return { rows = rows, total = total, slots = plan.slots }
end

-- adapters (thin; the modules are other features: F296 shopping list, the craft queue). -> count added
function BA.AddShopping(plan)
    local S = ns.Shop
    if not (S and S.AddItem) then return 0 end
    local n = 0
    for _, r in ipairs(BA.Shopping(plan).rows) do
        if pc(S.AddItem, r.id, r.qty, "manual", L["Bank alt"] .. " " .. r.where) then n = n + 1 end
    end
    return n
end
function BA.AddCrafts(plan, o)
    local Q = ns.Queue
    if not (Q and Q.Add) then return 0 end
    local n = 0
    for _, h in ipairs(BA.CraftHints(plan, o)) do
        if (tonumber(pc(Q.Add, h.spell, h.qty)) or 0) > 0 then n = n + 1 end
    end
    return n
end

---------------------------------------------------------------- parking spot and walking loop (pure over MapData)
local function ofSide(f, side)
    if side == "Horde" then return f == "H" or f == "AH" end
    return f == "A" or f == "AH"
end
local function dist(a, b, c) -- yards on foot between two map percent points
    local dx, dy = (a.x - b.x) * c.yards / 100, (a.y - b.y) * c.yards / 100
    return sqrt(dx * dx + dy * dy) * c.detour
end
-- every stop of a city for a side: banks, auctioneers, mailboxes (MapData v = { x, y, kind, faction, name }, m = { x, y, ... })
local function stops(zone, side)
    local d = ns.MapData and ns.MapData[zone]
    if not d then return nil end
    local b, a, m = {}, {}, {}
    for _, v in ipairs(d.v or {}) do
        if ofSide(v[4], side) then
            if v[3] == "bank" then b[#b + 1] = { kind = "bank", x = v[1], y = v[2], name = v[5] }
            elseif v[3] == "auction" then a[#a + 1] = { kind = "auction", x = v[1], y = v[2], name = v[5] } end
        end
    end
    local mm = d.m or {}
    for i = 1, #mm - 1, 2 do m[#m + 1] = { kind = "mailbox", x = mm[i], y = mm[i + 1], name = L["Mailbox"] } end
    if #b == 0 or #a == 0 or #m == 0 then return nil end
    return b, a, m
end
-- the shortest loop bank -> AH -> mailbox -> bank in one city -> { yards, seconds, stops = {bank, auction, mailbox, bank}, idle } | nil
function BA.Loop(zone, side)
    local c = BA.CITIES[zone]
    local b, a, m = stops(zone, side)
    if not (c and b) then return nil end
    local best
    for _, pb in ipairs(b) do for _, pa in ipairs(a) do for _, pm in ipairs(m) do
        local len = dist(pb, pa, c) + dist(pa, pm, c) + dist(pm, pb, c)
        if not best or len < best.yards - 1e-9 then best = { yards = len, b = pb, a = pa, m = pm } end
    end end end
    -- idle spot: the stop (or the middle of the three) with the shortest total walk to the other two
    local pts = { best.b, best.a, best.m, { kind = "idle", x = (best.b.x + best.a.x + best.m.x) / 3, y = (best.b.y + best.a.y + best.m.y) / 3 } }
    local idle, bs
    for _, p in ipairs(pts) do
        local s = dist(p, best.b, c) + dist(p, best.a, c) + dist(p, best.m, c)
        if not bs or s < bs - 1e-9 then idle, bs = p, s end
    end
    return { city = zone, town = c.town or zone, map = c.map, neutral = c.neutral and true or false, yards = best.yards, seconds = best.yards / BA.SPEED,
        stops = { best.b, best.a, best.m, best.b }, idle = { x = idle.x, y = idle.y, near = idle.kind ~= "idle" and idle.kind or nil, sum = bs / BA.SPEED } }
end
-- every candidate city for a side ("Alliance" | "Horde"; the neutral AH towns for both), shortest loop first
function BA.Rank(side)
    local out = {}
    for zone in pairs(BA.CITIES) do
        local r = BA.Loop(zone, side)
        if r then out[#out + 1] = r end
    end
    table.sort(out, function(a, b) if a.seconds ~= b.seconds then return a.seconds < b.seconds end return a.city < b.city end)
    return out
end
-- put stop i of a ranked spot on the one map pin (F048, owner "route"); only called from a click
function BA.PinStop(r, i)
    local P, s = ns.Pin, r and r.stops and r.stops[i]
    if not (P and P.Request and s) then return false end
    local placed = pc(P.Request, "route", { map = r.map, x = s.x, y = s.y, zone = r.city, title = (s.kind == "bank" and L["Bank"] or s.kind == "auction" and L["Auction house"] or L["Mailbox"]) .. " - " .. tostring(r.town), key = "bankalt" })
    return placed ~= false and placed ~= nil
end
function BA.PinClear() local P = ns.Pin; if P and P.Release then pc(P.Release, "route") end end

---------------------------------------------------------------- professions, race and class
-- o.profit(prof) = measured profit in copper (our crafting profit data), nil = unknown -> ranked list { prof, score, needsLevel, note }
function BA.Professions(o)
    o = o or {}
    local out = {}
    for _, p in ipairs(BA.PROFS) do
        local profit = o.profit and num(o.profit(p.prof))
        out[#out + 1] = { prof = p.prof, needsLevel = p.needsLevel, note = p.note, score = p.base + (profit and profit / G or 0), profit = profit }
    end
    table.sort(out, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.prof < b.prof end)
    return out
end
-- race and class hint for a side, built on the best loop city; level 1 is kept
function BA.Suggest(side, city)
    local list = BA.RACES[side == "Horde" and "Horde" or "Alliance"]
    local pick = list[1]
    for _, r in ipairs(list) do if r.city == city then pick = r; break end end
    return { race = pick.race, class = "MAGE", level = 1, city = pick.city, verify = true, why = L["Starts near a capital with bank, AH and mailbox; no race has a bag racial, so pick for the start zone"] }
end

---------------------------------------------------------------- prices, text, John tools
function BA.Price()
    local M, A = ns.Market, ns.AH
    if not (M and M.PriceAt) then return function() end end
    local mine = A and A.Mine and pc(A.Mine) or "Alliance"
    return function(id)
        local a, n = pc(M.PriceAt, id, mine), pc(M.PriceAt, id, "Neutral")
        a, n = pos(a), pos(n)
        if a and n then return math.min(a, n) end
        return a or n
    end
end
function BA.Side() local f = pc(_G.UnitFactionGroup, "player"); return f == "Horde" and "Horde" or "Alliance" end
local function icon(id)
    local C = _G.C_Item
    local t = C and C.GetItemIconByID and pc(C.GetItemIconByID, id)
    return t and ("|T" .. tostring(t) .. ":14|t ") or ""
end
-- the page text for one tier: lines
function BA.Lines(budget, side, o)
    o = o or {}
    o.price = o.price or BA.Price()
    local plan = BA.Plan(budget, o)
    local out = { string.format(L["Budget %s: %.0f slots"], coin(budget), plan.slots) .. " (" .. string.format(L["spent %s"], coin(plan.cost)) .. ")" }
    if plan.bankBuys > 0 then out[#out + 1] = string.format(L["Buy %.0f bank slot(s): %s"], plan.bankBuys, coin(plan.bankCost)) end
    for _, r in ipairs(BA.Shopping(plan).rows) do
        out[#out + 1] = string.format("%s%.0f x %s - %s each - %s", icon(r.id), r.qty, r.name, coin(r.unit), r.where == "vendor" and L["vendor"] or L["auction house"])
    end
    local anyAH = false
    for _, b in ipairs(BA.BAGS) do if b.ah and pos(o.price(b.id)) then anyAH = true break end end
    if not anyAH then out[#out + 1] = L["Warning: no auction house prices known, so this plan uses vendor bags only."] end
    for _, h in ipairs(BA.CraftHints(plan, o)) do
        out[#out + 1] = string.format(L["Craft cheaper: %s, make %.0f for %s instead of %s (%s)"], h.name, h.qty, coin(h.craft * h.qty), coin(h.buy * h.qty), h.prof)
    end
    return out, plan
end

local TL = ns.Tools
if TL then
    local function tierOf(g)
        local c = floor((num(g) or 0) * G + 0.5)
        for _, t in ipairs(BA.TIERS) do if t == c then return t end end
        error("gold must be 1, 10, 25, 50 or 100", 0)
    end
    local CAVEAT = "unverified game data (bag ids, slot costs, city sizes are estimates), owner verify"
    local function brief(p)
        local lines = {}
        for _, l in ipairs(p.lines) do lines[#lines + 1] = { id = l.id, name = l.name, qty = l.qty, unit = l.unit, where = l.where } end
        return { caveat = CAVEAT, budget = p.budget, cost = p.cost, slots = p.slots, bankBuys = p.bankBuys, bankCost = p.bankCost, bags = lines }
    end
    TL.Register("bankalt.plan", { kind = "read", desc = "Bank alt storage plan for a budget tier (1, 10, 25, 50 or 100 gold): bags, bank slot purchases, total slots",
        args = { gold = { type = "number", req = true, min = 1, max = 100 } }, returns = "{ budget, cost, slots, bankBuys, bags = { { id, name, qty, unit, where } } }",
        run = function(a) return brief(BA.Plan(tierOf(a.gold), { price = BA.Price() })) end })
    TL.Register("bankalt.loop", { kind = "read", desc = "Best parking spots for a bank alt, shortest bank-AH-mailbox walking loop first (seconds)",
        args = { side = { type = "enum", values = { "Alliance", "Horde" } } }, returns = "{ caveat, spots = { { city, town, seconds, neutral } } }",
        run = function(a)
            local out = {}
            for i, r in ipairs(BA.Rank(a.side or BA.Side())) do if i <= 5 then out[#out + 1] = { city = r.city, town = r.town, seconds = floor(r.seconds + 0.5), neutral = r.neutral } end end
            return { caveat = CAVEAT, spots = out }
        end })
    TL.Register("bankalt.professions", { kind = "read", desc = "Professions for a level 1 bank alt, best first, with 'needs levelling' marks",
        args = {}, returns = "{ { prof, score, needsLevel } }",
        run = function()
            local out = {}
            for _, p in ipairs(BA.Professions()) do out[#out + 1] = { prof = p.prof, score = floor(p.score), needsLevel = p.needsLevel } end
            return out
        end })
    TL.Register("bankalt.add_shopping", { kind = "action", desc = "Add a bank alt tier's bags to the shopping list",
        args = { gold = { type = "number", req = true, min = 1, max = 100 } }, returns = "{ added }",
        run = function(a) return { added = BA.AddShopping(BA.Plan(tierOf(a.gold), { price = BA.Price() })) } end })
    TL.Register("bankalt.add_crafts", { kind = "action", desc = "Queue the bags a tailor can craft cheaper for a bank alt tier",
        args = { gold = { type = "number", req = true, min = 1, max = 100 } }, returns = "{ added }",
        run = function(a) local o = { price = BA.Price() }; return { added = BA.AddCrafts(BA.Plan(tierOf(a.gold), o), o) } end })
    TL.Register("bankalt.pin_stop", { kind = "prepare", desc = "Prepare a button that pins a stop (1 bank, 2 auction house, 3 mailbox) of the best parking spot on the map",
        args = { stop = { type = "number", req = true, min = 1, max = 3 } }, returns = "{ prepared = label }",
        run = function(a)
            local r = BA.Rank(BA.Side())[1]
            if not r then error("no parking spot data", 0) end
            local i = floor(a.stop)
            return { label = L["Pin"] .. " " .. tostring(r.stops[i].kind) .. " " .. tostring(r.town), click = function() BA.PinStop(r, i) end }
        end })
    TL.Register("bankalt.roi", { kind = "read", desc = "Bag slot ROI: every way of gaining a storage slot (bag vendor/AH/craft, bank slot), copper per slot cheapest first",
        args = {}, returns = "{ caveat, rows = { { name, slots, cost, where, perSlot, kind } } }",
        run = function() return { caveat = CAVEAT, rows = BA.Roi({ price = BA.Price() }) } end })
end

---------------------------------------------------------------- the Market tab "Bank alt" (one tab, no window)
function BA.Build(parent)
    local Th = ns.Theme
    if not (_G.CreateFrame and Th and Th.Button and Th.Text) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local V = { tier = 2 }
    f.V = V
    local text = Th.Text(f, "", Th.C.text)
    text:SetPoint("TOPLEFT", 8, -40); text:SetPoint("BOTTOMRIGHT", -8, 40)
    text:SetJustifyH("LEFT"); text:SetJustifyV("TOP"); text:SetWordWrap(true)
    local x = 8
    for i, t in ipairs(BA.TIERS) do
        local b = Th.Button(f, string.format("%.0fg", t / G), 52, function() V.tier = i; f:Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", x, -8); x = x + 56
    end
    local function plan() return BA.Plan(BA.TIERS[V.tier], { price = BA.Price() }) end
    local add = Th.Button(f, L["Add to shopping list"], 150, function() BA.AddShopping(plan()) end, true, 20)
    add:SetPoint("BOTTOMLEFT", 8, 8)
    local craft = Th.Button(f, L["Add to craft queue"], 150, function() BA.AddCrafts(plan(), { price = BA.Price() }) end, false, 20)
    craft:SetPoint("LEFT", add, "RIGHT", 6, 0)
    local pin = Th.Button(f, L["Pin next stop"], 120, function()
        local r = V.rank and V.rank[1]
        if r then V.stop = (V.stop or 0) % 3 + 1; BA.PinStop(r, V.stop) end
    end, false, 20)
    pin:SetPoint("LEFT", craft, "RIGHT", 6, 0)
    function f:Refresh()
        local side = BA.Side()
        local lines = BA.Lines(BA.TIERS[V.tier], side)
        V.rank = BA.Rank(side)
        local r = V.rank[1]
        if r then
            lines[#lines + 1] = ""
            lines[#lines + 1] = string.format(L["Best parking: %s (loop %.0f s: bank, auction house, mailbox, bank)"], r.town, r.seconds)
            if r.neutral then lines[#lines + 1] = L["Neutral auction house (Blackwater cut applies)"] end
        end
        local prof = BA.Professions()[1]
        if prof then lines[#lines + 1] = string.format(L["Best profession: %s%s"], prof.prof, prof.needsLevel and (" (" .. L["needs levelling"] .. ")") or "") end
        lines[#lines + 1] = L["Owner verify: bag ids, slot costs and walk distances are estimates."]
        text:SetText(table.concat(lines, "\n"))
    end
    return f
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("bankalt", L["Bank alt"], function(pane) pg = BA.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end

return BA
