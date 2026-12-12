-- TorporSim: the crafting queue from aggro.torpor.dk (TSIM-QUEUE1, docs/addon-strings.md), kept in TorporSimCharDB.queue.
-- /tsim queue opens the paste box. With the trade skill window open a small panel beside it lists the queue lines, with the
-- reagents you have / need, and a "Craft next" button (a real click = hardware event) that crafts one batch with C_TradeSkillUI.CraftRecipe. A line counts
-- down on UNIT_SPELLCAST_SUCCEEDED (the game's "You create" loot line is the fallback for the same craft, never counted twice).
-- Every client call under pcall; nothing happens in combat.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Q = {}
ns.Queue = Q

local MAX_ITEMS, MAX_QTY, ROWS = 50, 200, 8 -- ponytail: first 8 lines of the queue shown, scroll if queues grow
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local PROF_ICON = { Alchemy = "Trade_Alchemy", Blacksmithing = "Trade_BlackSmithing", Cooking = "INV_Misc_Food_15",
    Enchanting = "Trade_Engraving", Engineering = "Trade_Engineering", Leatherworking = "Trade_LeatherWorking",
    Tailoring = "Trade_Tailoring", ["First Aid"] = "Spell_Holy_SealOfSacrifice", Jewelcrafting = "INV_Misc_Gem_01",
    Smelting = "Spell_Fire_FlameBlades", Mining = "Spell_Fire_FlameBlades" }

local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d) end end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function low(s) return type(s) == "string" and s:lower() or "" end
local function uint(v) return type(v) == "number" and v >= 0 and v == math.floor(v) and v < math.huge and v or nil end
local function pint(v) return uint(v) and v > 0 and v or nil end
local function txt(v, max) return type(v) == "string" and v ~= "" and (v:sub(1, max):gsub("|", "||")) or nil end
local function itemOf(s) return type(s) == "string" and tonumber(s:match("|Hitem:(%d+)")) or nil end

local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
function Q.Items() local q = db().queue; return type(q) == "table" and type(q.items) == "table" and q.items or {} end

---------------------------------------------------------------- import
local function mine(c)
    local me = low(pc(_G.UnitName, "player"))
    local n = low(c.name)
    return me ~= "" and (me == n or (c.surname and me == n .. " " .. low(c.surname)) or me:match("^(%S+)") == n and not c.surname)
end

-- -> queue | nil, message
function Q.Decode(s)
    if not ns.UnpackString or not ns.JsonDecode then return nil, L["Import is not loaded"] end
    local json, err = ns.UnpackString(s, { "TSIM-QUEUE1" }, 65536)
    if not json then return nil, err end
    local ok, p = pcall(ns.JsonDecode, json)
    local bad = L["Invalid queue string: copy it again from aggro.torpor.dk"]
    if not ok or type(p) ~= "table" or p.v ~= 1 or type(p.items) ~= "table" or type(p.char) ~= "table" or not txt(p.char.name, 64) then return nil, bad end
    if not mine(p.char) then return nil, string.format(L["This queue is for %s"], p.char.name) end
    local q = { at = txt(p.at, 32), items = {} }
    for i = 1, math.min(#p.items, MAX_ITEMS) do
        local e = p.items[i]
        if type(e) == "table" and pint(e.spellId) and pint(e.qty) and e.qty <= MAX_QTY and txt(e.name, 64) then
            q.items[#q.items + 1] = { spellId = e.spellId, itemId = pint(e.itemId), name = txt(e.name, 64), qty = e.qty,
                orderId = (pint(e.orderId) or txt(type(e.orderId) == "string" and e.orderId or nil, 40)) }
        end
    end
    if #q.items == 0 then return nil, bad end
    return q
end

function Q.Import(text)
    local q, err = Q.Decode(text)
    if not q then return false, err end
    db().queue = q
    Q.SyncShop()
    Q.Refresh()
    return true, string.format(L["Queue loaded: %d recipes to craft"], #q.items)
end

---------------------------------------------------------------- the open trade skill window
-- -> { prof, rows = { [i] = {name, spellId, itemId} } } or nil
function Q.Scan()
    local ts = ns.Compat.TradeSkill() -- classic GetTradeSkill* or Forever's C_TradeSkillUI; rows keyed by the index Compat.Craft takes
    if not ts or not ts.prof then return nil end
    local rows = {}
    for _, t in ipairs(ts.rows) do rows[t.index] = { name = t.name, itemId = t.itemId, spellId = t.spellId, reagents = t.reagents, made = t.made } end
    return { prof = ts.prof, rows = rows }
end

local function find(scan, l)
    for i, r in pairs(scan.rows) do
        if (r.spellId and r.spellId == l.spellId) or (r.itemId and r.itemId == l.itemId) or r.name == l.name then return i end
    end
end

local function otherProfession(l, prof)
    for name, p in pairs(db().professions or {}) do
        if name ~= prof and type(p) == "table" then
            for _, r in ipairs(p.recipes or {}) do if r.spellId == l.spellId or (l.itemId and r.itemId == l.itemId) then return true end end
        end
    end
end

-- reagents you have / need for one craft of a scanned row: -> craftable count, have-text
local function reagents(row)
    local list = row and row.reagents or {}
    if #list < 1 then return nil end
    local best, miss = math.huge, {}
    for _, rg in ipairs(list) do
        local need, have = rg.need, rg.have
        if type(need) == "number" and need > 0 and type(have) == "number" then
            best = math.min(best, math.floor(have / need))
            miss[#miss + 1] = have .. "/" .. need
        end
    end
    return best == math.huge and nil or best, table.concat(miss, " ")
end

-- the panel's lines for the open window: { {line, index, known, canCraft, reagents, icon} }
function Q.View()
    local scan, out = Q.Scan(), {}
    if not scan then return out end
    for _, l in ipairs(Q.Items()) do
        local i = find(scan, l)
        if i or not otherProfession(l, scan.prof) then
            local v = { line = l, index = i, known = i and true or false, made = i and scan.rows[i].made or 1, itemId = l.itemId or (i and scan.rows[i].itemId) }
            if i then v.canCraft, v.reagents = reagents(scan.rows[i]) end
            v.icon = (l.itemId and ns.Compat.ItemIcon(l.itemId)) or QMARK
            out[#out + 1] = v
        end
    end
    return out
end

-- bag room for a view line's output (Q.BagRoom's o): free slots of the plain bags 0-4 (profession bags and the reagent bag, bag 5,
-- take only their kind), room on the output's partial stack. ponytail: reagent stacks that empty are not counted (cautious cap).
-- No free-slot API, or a recipe that makes no item (an enchant): no cap.
function Q.RoomOf(v)
    local CC = _G.C_Container
    local f = (type(CC) == "table" and CC.GetContainerNumFreeSlots) or _G.GetContainerNumFreeSlots
    local id = v.itemId or v.line.itemId
    if type(f) ~= "function" or not id then return { free = 999 } end
    local free = 0
    for b = 0, 4 do
        local n, kind = pc(f, b)
        if (tonumber(kind) or 0) == 0 then free = free + (tonumber(n) or 0) end
    end
    local stack = tonumber((select(8, ns.Compat.ItemInfo(id)))) or 1
    local have = tonumber((ns.Compat.ItemCount(id))) or 0
    return { free = free, room = stack > 1 and (stack - have % stack) % stack or 0, stack = stack, made = v.made or 1 }
end
local function castTime(spellId)
    local S = _G.C_Spell
    local i = type(S) == "table" and pc(S.GetSpellInfo, spellId)
    return type(i) == "table" and (tonumber(i.castTime) or 0) / 1000 or 0
end
local function now() return tonumber((pc(_G.GetTime))) or os.time() end
-- Craft next: the first known line with reagents for at least one, one batch capped by bag room -> true when the craft call was made.
-- Nothing ready: Q.blocked names the missing tool or place (GetRecipeRequirements), the profession to open, or missing materials.
function Q.CraftNext()
    if inCombat() then return false end
    Q.blocked = nil
    local view = Q.View()
    for _, v in ipairs(view) do
        local n = math.min(v.line.qty, v.canCraft or v.line.qty)
        if v.known and n >= 1 then
            n = Q.BagRoom(n, Q.RoomOf(v))
            if n < 1 then Q.blocked = L["Bags full: make room first"]; Q.Refresh(); return false end
            local ok = ns.Compat.Craft(v.index, n)
            if ok then Q.batch = { n = n, ends = now() + Q.BatchSeconds(n, castTime(v.line.spellId)) }
            else Q.blocked = L["Cannot craft here"]; Q.Refresh() end -- the client refused (or has no CraftRecipe): say so, no Lua error
            return ok
        end
    end
    Q.blocked = Q.Why(view)
    Q.Refresh()
    return false
end
-- why nothing is ready: the first known line's unmet tool or place (GetRecipeRequirements), else missing materials, else the
-- profession to open -> text | nil
function Q.Why(view)
    local C = _G.C_TradeSkillUI
    for _, v in ipairs(view or Q.View()) do
        if v.known then
            local need = Q.Blocked(type(C) == "table" and pc(C.GetRecipeRequirements, v.index) or nil)
            return need and string.format(L["Needs %s nearby"], need) or L["Missing materials (on the Shopping list)"]
        end
    end
    local w = Q.Waiting()
    return w and string.format(L["Open %s first"], w) or nil
end

-- the open window's recipes as Q.Plan's env (same profession only; prices: our scans)
function Q.WindowEnv()
    local ts, CB, M = ns.Compat.TradeSkill(), ns.Crafts, ns.Market
    local bySpell, byItem = {}, {}
    for _, t in ipairs(ts and ts.rows or {}) do
        local rs = {}
        for _, rg in ipairs(t.reagents or {}) do if rg.id then rs[#rs + 1] = { id = rg.id, need = rg.need } end end
        local rec = { spellId = t.spellId, itemId = t.itemId, name = t.name, made = t.made or 1, reagents = rs, cd = CB and CB.Cooldown and CB.Cooldown({ n = t.name }) or nil }
        if t.spellId then bySpell[t.spellId] = rec end
        if t.itemId and not byItem[t.itemId] then byItem[t.itemId] = rec end
    end
    return { recipe = function(s) return bySpell[s] end, maker = function(id) return byItem[id] end,
        price = function(id) return M and M.Price and M.Price(id) or nil end,
        have = function(id) return tonumber((ns.Compat.ItemCount(id))) or 0 end }
end
-- "Add to queue" on the Craft dock: n of a recipe of the open window, with its cheaper prerequisites -> lines added
function Q.AddFromWindow(spellId, n)
    if inCombat() or not pint(spellId) then return 0 end
    local added = Q.Add(spellId, n or 1, Q.WindowEnv())
    if added > 0 then Q.panelOff = false; Q.tabClosed = false; Q.Open(true) end
    return added
end

-- the profession to open for the first queued line that the open window (or no window) cannot craft -> name | nil
function Q.Waiting()
    local scan = Q.Scan()
    for _, l in ipairs(Q.Items()) do
        if not (scan and find(scan, l)) then
            for name, p in pairs(db().professions or {}) do
                if type(p) == "table" and name ~= (scan and scan.prof) then
                    for _, r in ipairs(p.recipes or {}) do if r.spellId == l.spellId or (l.itemId and r.itemId == l.itemId) then return name end end
                end
            end
        end
    end
end

---------------------------------------------------------------- queue from the game (F285, spec naowh-craft-queue; pure parts first)
local DEPTH = 4
-- copper per unit of item id: bought, or made from its parts when that is cheaper (at most DEPTH levels; never from a cooldown
-- recipe; a part whose chain returns to an item in progress is bought) -> each, made (true when crafting wins)
local function unitCost(id, env, depth, seen)
    local buy = env.price and env.price(id)
    local rec = env.maker and env.maker(id)
    if not rec or rec.cd or depth >= DEPTH or seen[id] then return buy, false end
    seen[id] = true
    local c = 0
    for _, rg in ipairs(rec.reagents or {}) do
        local u = unitCost(rg.id, env, depth + 1, seen)
        if not u then c = nil; break end
        c = c + u * rg.need
    end
    seen[id] = nil
    local each = c and c / math.max(1, rec.made or 1)
    if each and (not buy or each < buy) then return each, true end
    return buy, false
end
-- n crafts of spellId -> lines {{spellId, itemId, name, qty, pre, reagents, made}}: the cheaper intermediate crafts first (deepest first),
-- for the shortfall after the bags only (env = {recipe(spell), maker(item), price(item), have(item)})
function Q.Plan(spellId, n, env)
    local top = env.recipe(spellId)
    if not top or not pint(n) then return {} end
    local left, out, by = {}, {}, {}
    local function avail(id) if left[id] == nil then left[id] = math.max(0, (env.have and env.have(id)) or 0) end return left[id] end
    local function add(rec, qty, pre)
        local key = rec.spellId .. (pre and "p" or "")
        local l = by[key]
        if l then l.qty = l.qty + qty; return end
        l = { spellId = rec.spellId, itemId = rec.itemId, name = rec.name, qty = qty, pre = pre or nil, reagents = rec.reagents, made = rec.made }
        by[key] = l; out[#out + 1] = l
    end
    local function need(rec, crafts, depth, seen)
        for _, rg in ipairs(rec.reagents or {}) do
            local want = rg.need * crafts
            local use = math.min(avail(rg.id), want)
            left[rg.id] = left[rg.id] - use
            local short = want - use
            local m = short > 0 and env.maker and env.maker(rg.id)
            if m and not m.cd and depth < DEPTH and not seen[rg.id] then
                local _, made = unitCost(rg.id, env, depth, seen)
                if made then
                    seen[rg.id] = true
                    local c = math.ceil(short / math.max(1, m.made or 1))
                    need(m, c, depth + 1, seen)
                    add(m, c, true)
                    seen[rg.id] = nil
                end
            end
        end
    end
    need(top, n, 0, { [top.itemId or -1] = true })
    add(top, n, false)
    return out
end
-- Plan + store: prerequisites before the regular lines, the same recipe merges -> lines added
function Q.Add(spellId, n, env)
    local d = db()
    d.queue = type(d.queue) == "table" and d.queue or {}
    d.queue.items = type(d.queue.items) == "table" and d.queue.items or {}
    local items, added = d.queue.items, 0
    for _, l in ipairs(Q.Plan(spellId, n, env)) do
        local hit
        for _, x in ipairs(items) do if x.spellId == l.spellId and (x.pre or false) == (l.pre or false) and x.orderId == nil and not x.restock then hit = x end end -- never into a guild order's line or a restock line (Queue restock replaces those)
        if hit then hit.qty = math.min(MAX_QTY, hit.qty + l.qty); added = added + 1
        elseif #items < MAX_ITEMS then
            local at = #items + 1
            if l.pre then for i, x in ipairs(items) do if not x.pre then at = i; break end end end
            table.insert(items, at, l); added = added + 1
        end
    end
    Q.SyncShop()
    Q.Refresh()
    return added
end
-- what the queue still needs: every line's reagents minus what queued lines make -> {[item] = n}
function Q.Demand(items, recipeOf)
    local need, made = {}, {}
    for _, l in ipairs(items or {}) do
        local rec = l.reagents and l or (recipeOf and recipeOf(l.spellId))
        if rec and (l.qty or 0) > 0 then
            for _, rg in ipairs(rec.reagents or {}) do need[rg.id] = (need[rg.id] or 0) + rg.need * l.qty end
            local out = rec.itemId or l.itemId
            if out then made[out] = (made[out] or 0) + (rec.made or 1) * l.qty end
        end
    end
    for id, n in pairs(need) do
        local left = n - (made[id] or 0)
        need[id] = left > 0 and left or nil
    end
    return need
end
-- a queued recipe's reagents for lines that carry none (pasted from the site, added on the Crafts pages): the open window first, else
-- the guild pack's Crafts data (r = {id, n, ...}, c = made, i = item) -> {itemId, made, reagents} | nil
local dataIdx, dataOf
function Q.RecipeOf(spellId, win)
    local w = (win or Q.WindowEnv()).recipe(spellId)
    if w then return w end
    local CB = ns.Crafts
    local data = CB and CB.Data and CB.Data()
    if not data then return nil end
    if dataOf ~= data then
        dataIdx, dataOf = {}, data
        for _, pd in pairs(data.profs or {}) do for _, r in ipairs(pd.recipes or {}) do if r.s then dataIdx[r.s] = r end end end
    end
    local r = dataIdx[spellId]
    if not r then return nil end
    local rs, x = {}, r.r or {}
    for i = 1, #x - 1, 2 do rs[#rs + 1] = { id = x[i], need = x[i + 1] } end
    return { itemId = r.i, made = r.c or 1, reagents = rs }
end
-- RecipeOf with the open window read once (Demand asks per line)
function Q.Lookup() local win = Q.WindowEnv(); return function(s) return Q.RecipeOf(s, win) end end
-- the Shopping list's "Craft queue" lines follow the queue (Shop subtracts the bags; rebuilt after every add, craft and import)
function Q.SyncShop()
    local S = ns.Shop
    if not (S and S.SetSource and S.Lines) then return end
    local items, G = {}, ns.Groups
    for id, n in pairs(Q.Demand(Q.Items(), Q.Lookup())) do -- F380: a mat in a group with a shop operation gets its max price
        items[#items + 1] = { id = id, qty = n, max = G and G.Price and (G.Price(id, "shop", "max")) or nil }
    end
    table.sort(items, function(a, b) return a.id < b.id end)
    S.SetSource(S.Lines(), "queue", items)
    if S.Changed then S.Changed() end
end
-- casts of a batch that fit the bags (o = {free slots, room on output stacks, stack, made a cast, mats = {{need a cast, stacks}}});
-- reagents come out of the smallest stacks first and an emptied stack frees its slot. At most 200 simulated.
function Q.BagRoom(n, o)
    local free, room, stack, made = o.free or 0, o.room or 0, math.max(1, o.stack or 1), o.made or 1
    local mats = {}
    for i, m in ipairs(o.mats or {}) do
        local s = {}
        for j, c in ipairs(m.stacks or {}) do s[j] = c end
        table.sort(s)
        mats[i] = { need = m.need, stacks = s }
    end
    for k = 1, math.min(n, 200) do
        for _, m in ipairs(mats) do
            local take = m.need
            while take > 0 and #m.stacks > 0 do
                local t = math.min(m.stacks[1], take)
                m.stacks[1] = m.stacks[1] - t; take = take - t
                if m.stacks[1] == 0 then table.remove(m.stacks, 1); free = free + 1 end
            end
            if take > 0 then return k - 1 end
        end
        local put = made
        local r = math.min(room, put)
        room, put = room - r, put - r
        while put > 0 and free > 0 do
            free = free - 1
            local t = math.min(stack, put)
            put = put - t; room = room + stack - t
        end
        if put > 0 then return k - 1 end
    end
    return math.min(n, 200)
end
-- the first unmet requirement (GetRecipeRequirements: {{name, met}}) -> name | nil
function Q.Blocked(reqs)
    for _, r in ipairs(type(reqs) == "table" and reqs or {}) do if type(r) == "table" and r.met == false and type(r.name) == "string" then return r.name end end
end
-- seconds a batch takes; Forever may report a 0 cast time before the first cast: 3 s then
function Q.BatchSeconds(casts, castTime) return casts * ((castTime or 0) > 0 and castTime or 3) end

---------------------------------------------------------------- restock from craft operations (F380, spec tsm-ah-money.md M5)
-- A grouped item's craft operation (Groups.lua) keeps N in stock (bags, bank, alts, mail, our auctions), crafting at most M a run,
-- when its profit after the 5% cut and the deposit reaches the min profit. "Queue restock" replaces the old restock lines (hand-added
-- and order lines stay); each says why. Pure parts take env = {stock(id), value(text, id), cost(id), deposit(id, qty)}.
Q.CUT = 0.05
local function coin(c) local Th = ns.Theme; return Th and Th.Coin and Th.Coin(c) or tostring(c) end
-- qty crafts of item id -> {sell, cost, cut, deposit, profit (before cut and deposit), net} | nil, why
function Q.Money(id, qty, sellText, env)
    local s, c = env.value(sellText, id), env.cost(id)
    if not s then return nil, L["no sell price"] end
    if not c then return nil, L["no craft cost"] end
    local m = { sell = s * qty, cost = c * qty }
    m.cut = math.floor(m.sell * Q.CUT)
    m.deposit = math.floor((env.deposit and env.deposit(id, qty) or 0) + 0.5)
    m.profit = m.sell - m.cost
    m.net = m.profit - m.cut - m.deposit
    return m
end
-- cands {{id, spellId, name, made (a cast), op = craft operation}} -> lines (qty in casts; restock N and max M count items) (queue lines with why and net each), skipped {{id, name, why}}
function Q.Restock(cands, env)
    local lines, skipped = {}, {}
    for _, c in ipairs(cands) do
        local o = c.op
        local n = math.floor(tonumber(o.restock) or 0)
        if n > 0 then
            local have = env.stock(c.id) or 0
            local qty = n - have
            if (tonumber(o.maxCraft) or 0) > 0 then qty = math.min(qty, math.floor(o.maxCraft)) end
            local haveTxt = string.format(L["have %.0f of %.0f"], have, n)
            local m, e = nil, haveTxt
            local minP = env.value(o.minProfit, c.id)
            if qty >= 1 then
                m, e = Q.Money(c.id, 1, o.sell, env)
                if m and not minP then m, e = nil, L["the min profit has no value yet"]
                elseif m and m.net < minP then m, e = nil, string.format(L["profit %s is under your min %s"], coin(m.net), coin(minP)) end
            end
            if m then
                local made = math.max(1, c.made or 1)
                lines[#lines + 1] = { spellId = c.spellId, itemId = c.id, name = c.name, qty = math.min(math.ceil(qty / made), MAX_QTY), made = made, restock = true, net = m.net,
                    why = string.format(L["profit %s, %s"], coin(m.net), haveTxt) }
            else skipped[#skipped + 1] = { id = c.id, name = c.name, why = e } end
        end
    end
    return lines, skipped
end
-- per queued line (intermediate crafts skipped: they are mats) -> rows {line, money | nil}, total {net, profit, unpriced}
function Q.Profit(items, env, sellOf)
    local rows, tot = {}, { net = 0, profit = 0, unpriced = 0 }
    for i, l in ipairs(items or {}) do
        local m = not l.pre and l.itemId and (l.qty or 0) > 0 and Q.Money(l.itemId, l.qty * math.max(1, l.made or 1), sellOf(l.itemId), env) or nil
        rows[i] = { line = l, money = m, net = m and m.net or nil }
        if m then tot.net, tot.profit = tot.net + m.net, tot.profit + m.profit
        elseif not l.pre then tot.unpriced = tot.unpriced + 1 end
    end
    return rows, tot
end
-- the item's sell price string: its craft operation's, else the default
function Q.SellText(id)
    local G = ns.Groups
    local o = G and G.ItemOp and G.ItemOp(id, "craft")
    return o and o.sell or "first(mv, avg7)"
end
-- stock of an item: bags + bank now, our mail and auctions from the alt store, and every alt of this realm and faction (F357 store)
local STORE = { "bags", "reagent", "keyring", "bank", "mail", "ah" }
function Q.Stock(id)
    local CI = _G.C_Item
    local n = tonumber((pc(type(CI) == "table" and CI.GetItemCount or _G.GetItemCount, id, true))) or 0
    local d, C = _G.TorporSimDB, ns.Chars
    if not (C and C.Items and type(d) == "table" and type(d.chars) == "table") then return n end
    local me = ns.CharKey and ns.CharKey()
    local fac, realm = pc(_G.UnitFactionGroup, "player"), ns.RealmName and ns.RealmName()
    for k, e in pairs(d.chars) do
        if type(e) == "table" and not e.hidden and not (fac and e.faction and e.faction ~= fac) and not (realm and e.realm and e.realm ~= realm) then
            for _, w in ipairs(STORE) do
                if k ~= me or w == "mail" or w == "ah" then
                    for _, it in ipairs(C.Items(e, w) or {}) do if type(it) == "table" and tonumber(it[1]) == id then n = n + (tonumber(it[2]) or 1) end end
                end
            end
        end
    end
    return n
end
function Q.LiveEnv()
    local PS, S, G = ns.PriceString, ns.Sell, ns.Groups
    local function value(text, id) if PS and PS.Value then return (PS.Value(text, id)) end end
    return { stock = Q.Stock, value = value, cost = function(id) return value("craftcost", id) end,
        deposit = function(id, qty)
            if not (S and S.EstDeposit) then return 0 end
            local o = G and G.ItemOp and G.ItemOp(id, "auction")
            return S.EstDeposit(value("vendorsell", id), qty, o and o.duration or 2)
        end }
end
-- group path p is root or under it (root nil: every group)
function Q.Under(p, root) return not root or (p ~= nil and (p == root or p:sub(1, #root + 1) == root .. "/")) end
-- grouped items (path and its sub-groups; nil = every group) whose craft operation restocks -> cands, skipped (no recipe, bad string)
function Q.RestockCandidates(path)
    local G, cands, skipped = ns.Groups, {}, {}
    if not (G and G.Paths) then return cands, skipped end
    local root = path and G.Norm(path)
    if path and not root then return cands, skipped end
    local known, look = {}, Q.Lookup()
    for _, p in pairs(db().professions or {}) do
        for _, r in ipairs(type(p) == "table" and p.recipes or {}) do if r.itemId and r.spellId and not known[r.itemId] then known[r.itemId] = r end end
    end
    for _, p in ipairs(G.Paths()) do
        if Q.Under(p, root) then
            for _, id in ipairs(G.Items(p)) do
                local o, opName = G.ItemOp(id, "craft")
                if o and (tonumber(o.restock) or 0) > 0 then
                    local r = known[id]
                    if not G.OpValid("craft", opName) then skipped[#skipped + 1] = { id = id, why = L["price string invalid"] }
                    elseif not r then skipped[#skipped + 1] = { id = id, why = L["no recipe known on this character"] }
                    else
                        local rec = look(r.spellId)
                        cands[#cands + 1] = { id = id, spellId = r.spellId, name = r.name or ("#" .. id), made = rec and rec.made, op = o }
                    end
                end
            end
        end
    end
    return cands, skipped
end
-- what Queue restock would do -> {lines, skipped, net (total, each line's net x qty)}
function Q.RestockPreview(path, env)
    env = env or Q.LiveEnv()
    local cands, skipped = Q.RestockCandidates(path)
    local lines, s2 = Q.Restock(cands, env)
    for _, s in ipairs(s2) do skipped[#skipped + 1] = s end
    local net = 0
    for _, l in ipairs(lines) do net = net + l.net * l.qty * l.made end
    return { lines = lines, skipped = skipped, net = net }
end
-- "Queue restock": the old restock lines out, the new ones in (with their reagents for Shopping) -> preview + added
function Q.QueueRestock(path, env)
    if inCombat() then return { lines = {}, skipped = {}, net = 0, added = 0 } end
    local r = Q.RestockPreview(path, env)
    local d = db()
    d.queue = type(d.queue) == "table" and d.queue or {}
    d.queue.items = type(d.queue.items) == "table" and d.queue.items or {}
    local items = d.queue.items
    local G = ns.Groups
    local root = path and G and G.Norm(path)
    for i = #items, 1, -1 do -- only this run's groups: another group's restock lines stay
        local l = items[i]
        if l.restock and Q.Under(G and l.itemId and G.GroupOf(l.itemId), root) then table.remove(items, i) end
    end
    r.added = 0
    local look = Q.Lookup()
    for _, l in ipairs(r.lines) do
        if #items >= MAX_ITEMS then break end
        local rec = look(l.spellId)
        l.reagents = rec and rec.reagents or nil
        items[#items + 1] = l
        r.added = r.added + 1
    end
    Q.SyncShop()
    Q.Refresh()
    return r
end

---------------------------------------------------------------- vendor strip (F172)
Q.AUTO_CAP = 1500000 -- 150 g: auto-buy leaves a dearer basket to the Buy all button
-- merchant rows {index, id, price, stack (per purchase), avail (-1 = unlimited), ext (extended cost)}, need {[id] = n}
-- -> {{index, id, purchases, qty, cost}}: whole purchases rounded up, capped by limited stock; plain gold only
function Q.VendorBuys(merchant, need)
    local out = {}
    for _, m in ipairs(merchant or {}) do
        local want = m.id and need[m.id]
        if want and want > 0 and not m.ext and (m.price or 0) > 0 then
            local stack = math.max(1, m.stack or 1)
            local p = math.ceil(want / stack)
            if (m.avail or -1) >= 0 then p = math.min(p, m.avail) end
            if p > 0 then out[#out + 1] = { index = m.index, id = m.id, purchases = p, qty = p * stack, cost = p * m.price } end
        end
    end
    return out
end
-- opt-in auto-buy: once per merchant visit, Shift at open skips that visit, never in combat, nothing at or over AUTO_CAP
-- -> buys | nil, why
function Q.AutoBuy(visit, buys, o)
    if not o.on or o.combat or visit.spent then return nil end
    visit.spent = true
    if o.shift then return nil, "shift" end
    local total = 0
    for _, b in ipairs(buys) do total = total + b.cost end
    if total >= Q.AUTO_CAP then return nil, "cap" end
    return #buys > 0 and buys or nil
end

---------------------------------------------------------------- counting down
local function done(l)
    local items = Q.Items()
    for i, x in ipairs(items) do if x == l then table.remove(items, i); break end end
    if l.orderId then print(string.format(L["Order #%s done \226\128\148 mail it"], tostring(l.orderId))) end
end

-- one crafted: by spell id (the cast), else by item id (the "You create" loot line)
local function crafted(l, byLoot)
    if byLoot and (l.skipLoot or 0) > 0 then l.skipLoot = l.skipLoot - 1; return end -- the cast already counted this one
    if not byLoot then l.skipLoot = (l.skipLoot or 0) + 1 end
    l.qty = l.qty - 1
    if l.qty <= 0 then done(l) end
    Q.SyncShop()
    Q.Refresh()
end

function Q.OnCast(spellId)
    if inCombat() then return end
    for _, l in ipairs(Q.Items()) do if l.spellId == spellId then return crafted(l, false) end end
end

function Q.OnLoot(msg)
    if inCombat() or type(msg) ~= "string" or NS(msg) == nil or not msg:find("^You create") then return end
    local id = itemOf(msg)
    if not id then return end
    for _, l in ipairs(Q.Items()) do if l.itemId == id then return crafted(l, true) end end
end

---------------------------------------------------------------- panel
local TH = ns.Theme
local P
-- F312: the queue is a tab of the profession window by default: a "Queue" tab on its bottom edge opens a drawer hanging off it (moves
-- with it, one window). "Beside" (button on the drawer, saved in TorporSimDB.craft.queueDock) goes back to the old panel next to it.
-- When another addon replaced the window (no TradeSkillFrame/ProfessionsFrame) a fixed spot on screen, never off-screen.
local function cdb()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.craft = type(d.craft) == "table" and d.craft or {}
    return d.craft
end
function Q.Mode() return cdb().queueDock == "beside" and "beside" or "tab" end
local function frameOk(f) return type(f) == "table" and f.GetRight and pcall(f.GetRight, f) end
local DOCK_H, DRAWER_GAP = 360, 24 -- Craft.lua's dock height; the drawer starts this far under the window (room for the tab)
-- true when the drawer (dock + queue panel) fits between the window's bottom edge and the screen bottom
local function roomBelow(f)
    local ok, bottom = pcall(f.GetBottom, f)
    if not ok or type(bottom) ~= "number" then return true end -- unknown: assume there is
    local sc = pc(f.GetEffectiveScale); if type(sc) ~= "number" or sc <= 0 then sc = 1 end
    local dock = _G.TorporSimCraftDock
    local need = DRAWER_GAP + (40 + ROWS * 22 + 48) + (type(dock) == "table" and DOCK_H + 4 or 0)
    return bottom * sc >= need
end
local function tabbed(f) return Q.Mode() == "tab" and frameOk(f) and roomBelow(f) end
-- Craft.lua's dock: under the window in the same drawer in tab mode (hidden with it), else its old place beside the window
function Q.PlaceDock()
    local dock, f = _G.TorporSimCraftDock, ns.Compat.TradeFrame()
    if type(dock) ~= "table" or not frameOk(f) then return end
    pcall(dock.ClearAllPoints, dock)
    if tabbed(f) then
        pcall(dock.SetPoint, dock, "TOPLEFT", f, "BOTTOMLEFT", 0, -DRAWER_GAP); dock.placed = "tab"
        pcall(Q.tabClosed and dock.Hide or dock.Show, dock)
    else
        pcall(dock.SetPoint, dock, "TOPLEFT", f, "TOPRIGHT", 2, -10); dock.placed = "beside"
        pcall(dock.Show, dock)
    end
end
function Q.Anchor()
    if not P then return end
    local f = ns.Compat.TradeFrame()
    local dock = _G.TorporSimCraftDock -- Craft.lua's dock sits on the same edge: go beside it, never over it
    P:ClearAllPoints(); P.below = nil
    if tabbed(f) then
        pcall(P.SetParent, P, f); P.placed = "tab"
        if type(dock) == "table" and dock.placed == "tab" then P:SetPoint("TOPLEFT", dock, "BOTTOMLEFT", 0, -4); P.below = dock
        else P:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -DRAWER_GAP) end
        return
    end
    pcall(P.SetParent, P, _G.UIParent)
    if type(dock) == "table" and dock.IsShown and pcall(dock.IsShown, dock) and dock:IsShown() then P:SetPoint("TOPLEFT", dock, "TOPRIGHT", 4, 10); P.placed = "beside"
    elseif frameOk(f) then P:SetPoint("TOPLEFT", f, "TOPRIGHT", 4, 0); P.placed = "beside"
    else P:SetPoint("TOPLEFT", _G.UIParent, "TOPLEFT", 40, -200); P.placed = "screen" end
end
local tab
function Q.Tab() return tab end
local function tabSync()
    local f = ns.Compat.TradeFrame()
    local want = tabbed(f) and (#Q.Items() > 0 or type(_G.TorporSimCraftDock) == "table")
    if not want then if tab then tab:Hide() end return end
    if not tab and _G.CreateFrame and TH then
        local ok, b = pcall(_G.CreateFrame, "Button", "TorporSimQueueTab", f)
        if ok and b then
            pcall(function()
                b:SetSize(120, 24); b:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, 2)
                local bg = b:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
                b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(16, 16); b.icon:SetPoint("LEFT", 6, 0); b.icon:SetTexture("Interface\\AddOns\\TorporSim\\Media\\craft_queue")
                b.text = TH.Text(b, L["Craft/Queue"]); b.text:SetPoint("LEFT", b.icon, "RIGHT", 4, 0)
                b:SetScript("OnClick", function() Q.ToggleTab() end)
            end)
            tab = b
        end
    end
    if tab then pcall(tab.SetParent, tab, f); tab:Show() end
end
-- the tab's click: open or close the drawer (this visit)
function Q.ToggleTab()
    if Q.panelOff and not Q.tabClosed then Q.panelOff = false; Q.Open(true); return true end -- autoshow off: the click brings the queue panel
    Q.tabClosed = not Q.tabClosed
    if Q.tabClosed then if P then P:Hide() end Q.PlaceDock() else Q.Open(true) end
    return not Q.tabClosed
end
-- "tab" | "beside": saved; applies now
function Q.SetMode(m)
    if m ~= "tab" and m ~= "beside" then return false end
    cdb().queueDock = m
    Q.tabClosed = false; Q.panelOff = false
    if P and P:IsShown() then Q.Open(true) else Q.PlaceDock(); tabSync() end
    return true
end
local function build()
    if P or not _G.CreateFrame or not TH then return P end
    P = TH.Panel(_G.UIParent, TH.C.panel, TH.C.border)
    P:SetSize(250, 40 + ROWS * 22 + 64)
    Q.Anchor()
    P.icon = P:CreateTexture(nil, "ARTWORK"); P.icon:SetSize(18, 18); P.icon:SetPoint("TOPLEFT", 8, -8)
    P.title = TH.Heading(P, L["Craft queue"], 12); P.title:SetPoint("LEFT", P.icon, "RIGHT", 6, 0)
    P.title:SetWidth(140); P.title:SetWordWrap(false) -- stops before the Beside / As tab button
    P.rows = {}
    for i = 1, ROWS do
        local r = {}
        r.icon = P:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(18, 18); r.icon:SetPoint("TOPLEFT", 8, -34 - (i - 1) * 22)
        r.text = TH.Text(P, ""); r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.text:SetWidth(210); r.text:SetWordWrap(false)
        P.rows[i] = r
    end
    P.btn = TH.Button(P, L["Craft next"], 120, function() Q.CraftNext() end, true)
    P.btn:SetPoint("BOTTOM", 0, 8)
    P.status = TH.Text(P, "", TH.C.muted); P.status:SetPoint("BOTTOMLEFT", 8, 32); P.status:SetWidth(234); P.status:SetWordWrap(false)
    P.mode = TH.Button(P, "", 70, function() Q.SetMode(Q.Mode() == "tab" and "beside" or "tab") end, false, 18)
    P.mode:SetPoint("TOPRIGHT", -6, -8)
    P.profit = TH.Text(P, "", TH.C.gold); P.profit:SetPoint("BOTTOMLEFT", 8, 48); P.profit:SetWidth(234); P.profit:SetWordWrap(false)
    return P
end

-- the dock and tab follow the window and the queue (Craft.lua calls this after it mounts the dock)
function Q.Sync()
    Q.PlaceDock(); if P then Q.Anchor() end
    tabSync()
    if P and P:IsShown() and (#Q.Items() == 0 or (tabbed(ns.Compat.TradeFrame()) and (Q.tabClosed or Q.panelOff))) then P:Hide() end
end
function Q.Refresh()
    Q.Sync()
    if not P or not P:IsShown() then return end
    local scan = Q.Scan()
    local prof = scan and scan.prof
    P.icon:SetTexture("Interface\\Icons\\" .. (PROF_ICON[prof or ""] or "INV_Misc_QuestionMark"))
    P.title:SetText(string.format(L["Craft queue: %s"], tostring(prof or "?")))
    P.mode:SetText(Q.Mode() == "tab" and L["Beside"] or L["As tab"])
    local view, any = Q.View(), false
    local prows, tot = Q.Profit(Q.Items(), Q.LiveEnv(), Q.SellText) -- F380: after the 5% cut and the deposit
    local netOf = {}
    for _, pr in ipairs(prows) do netOf[pr.line] = pr.net end
    local short = TH.CoinShort or tostring
    for i, r in ipairs(P.rows) do
        local v = view[i]
        r.shown = v and true or false
        if v then
            local l = v.line
            r.icon:SetTexture(v.icon); r.icon:Show()
            local s = string.format("%s x%d", l.name, l.qty)
            if not v.known then s = s .. " (" .. L["not known"] .. ")"
            elseif v.reagents then s = s .. "  " .. v.reagents end
            if netOf[l] then s = s .. "  " .. (netOf[l] >= 0 and "+" or "") .. short(netOf[l]) end
            if v.known and (v.canCraft or 1) >= 1 then any = true end
            r.line = s; r.text:SetText(s); r.text:Show()
            local c = v.known and TH.C.text or TH.C.muted
            r.text:SetTextColor(c[1], c[2], c[3])
        else r.line = nil; r.icon:Hide(); r.text:Hide() end
    end
    if P.btn.SetEnabled then P.btn:SetEnabled(any) end
    local pl = string.format(L["Profit after cut + deposit: %s"], short(tot.net)) .. (tot.unpriced > 0 and ("  " .. string.format(L["(%.0f without a price)"], tot.unpriced)) or "")
    P.profit.line = pl; P.profit:SetText(pl)
    local b, st = Q.batch, Q.blocked
    if not st and b and now() < b.ends + 5 then st = string.format(L["Batch of %.0f: about %.0f s left"], b.n, math.max(0, b.ends - now())) end
    if not st and not any then st = Q.Why(view) end
    P.status.line = st or ""; P.status:SetText(st or "")
end
Q.Panel = function() return P end

function Q.Open(show)
    if not show then if P then P:Hide() end if tab then tab:Hide() end return end
    if #Q.Items() == 0 then if P then P:Hide() end Q.PlaceDock(); tabSync(); return end
    if not build() then return end
    Q.PlaceDock(); Q.Anchor(); tabSync()
    if tabbed(ns.Compat.TradeFrame()) and (Q.tabClosed or Q.panelOff) then P:Hide(); return end
    P:Show(); Q.Refresh()
end

-- the craft events are only registered while a trade skill window is open (nothing to count otherwise)
local function craftEvents(f, on)
    local unreg = f.UnregisterEvent
    if on then
        if f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SUCCEEDED", "player") else pcall(f.RegisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED") end
        pcall(f.RegisterEvent, f, "CHAT_MSG_LOOT")
    elseif unreg then
        pcall(unreg, f, "UNIT_SPELLCAST_SUCCEEDED"); pcall(unreg, f, "CHAT_MSG_LOOT")
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE" }) do pcall(f.RegisterEvent, f, e) end
    local G = ns.Guard or function(_, fn) return fn end
    local pending
    f:SetScript("OnEvent", G("Queue.OnEvent", function(_, e, a, _, c)
        if e == "TRADE_SKILL_CLOSE" then craftEvents(f, false); return Q.Open(false) end
        if e == "TRADE_SKILL_LIST_UPDATE" then e = "TRADE_SKILL_UPDATE" end
        if e == "TRADE_SKILL_SHOW" or e == "TRADE_SKILL_UPDATE" then
            if e == "TRADE_SKILL_SHOW" then craftEvents(f, true) end
            if e == "TRADE_SKILL_SHOW" then
                Q.tabClosed = false
                Q.panelOff = (ns.Settings and not ns.Settings.Get("queueAutoShow")) and tabbed(ns.Compat.TradeFrame()) or false
            end
            if inCombat() then return end
            if P and P:IsShown() then
                -- UPDATE fires per craft and per filter click: one refresh per burst
                local T = _G.C_Timer
                if e == "TRADE_SKILL_UPDATE" and type(T) == "table" and T.After then
                    if pending then return end
                    pending = true
                    return T.After(0.3, function() pending = false; pcall(Q.Refresh) end)
                end
                return Q.Refresh()
            end
            local off = ns.Settings and not ns.Settings.Get("queueAutoShow")
            if off then
                if tabbed(ns.Compat.TradeFrame()) then return Q.Open(true) end -- the tab and the Craft dock stay; only the queue panel waits for a click
                return
            end
            return Q.Open(true)
        end
        if e == "UNIT_SPELLCAST_SUCCEEDED" then if a == "player" then Q.OnCast(c) end return end
        Q.OnLoot(a)
    end))
end

---------------------------------------------------------------- vendor strip beside an open merchant (F172)
-- The queue's reagents this merchant sells for plain gold: a row per item (click: buy it), Buy all, and the opt-in auto-buy once per
-- visit (TorporSimDB.craft.vendorAuto; Shift held at open skips; under 150 g). What landed in the bags lowers the need by itself
-- (Demand minus bag count), so a purchase is never counted twice. Never in combat. BuyMerchantItem: unknown-probe on Forever.
local function vdb()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.craft = type(d.craft) == "table" and d.craft or {}
    return d.craft
end
function Q.MerchantRows()
    local out = {}
    local n = tonumber((pc(_G.GetMerchantNumItems))) or 0
    for i = 1, math.min(n, 200) do
        local id = tonumber((pc(_G.GetMerchantItemID, i)))
        local _, _, price, stack, avail, _, _, ext = ns.Compat.MerchantItemInfo(i)
        if id then out[#out + 1] = { index = i, id = id, price = tonumber(price), stack = tonumber(stack) or 1, avail = tonumber(avail) or -1, ext = ext and true or nil } end
    end
    return out
end
-- bought this visit and maybe not in the bags yet: {[id] = {qty, base (bag count at the buy), at}}. A buy counts as landed at once, so a
-- second click before BAG_UPDATE never buys the same basket again; it expires after 10 s (refused or lost buys show up again)
local pending = {}
-- the queue's shortfall after the bags -> {[id] = n}
function Q.Shortfall()
    local need, t = {}, now()
    for id, n in pairs(Q.Demand(Q.Items(), Q.Lookup())) do
        local have = tonumber((ns.Compat.ItemCount(id))) or 0
        local p = pending[id]
        if p and t - p.at < 10 then have = math.max(have, p.base + p.qty) else pending[id] = nil end
        local left = n - have
        if left > 0 then need[id] = left end
    end
    return need
end
-- buy one row: stack-sold items one purchase per call (BuyMerchantItem's quantity differs between clients for stacks; 1 never
-- over-buys), single items in calls of up to the merchant's max stack. -> copper spent (as asked), false when refused
function Q.BuyRow(b)
    if inCombat() or type(_G.BuyMerchantItem) ~= "function" then return false end
    local money = tonumber((pc(_G.GetMoney))) or 0
    if money < b.cost then print(L["TorporSim: not enough gold for that"]); return false end
    local p, t = pending[b.id], now()
    if p and t - p.at >= 10 then p = nil end
    local stacked = (b.qty or 0) > (b.purchases or 0)
    local asked = stacked and math.min(b.purchases, 20) * (b.qty / b.purchases) or b.qty -- what this call requests, not the whole need
    pending[b.id] = { qty = (p and p.qty or 0) + asked, base = p and p.base or tonumber((ns.Compat.ItemCount(b.id))) or 0, at = t }
    local T = _G.C_Timer -- refused or lost buys come back on the strip once the pending window ends
    if type(T) == "table" and T.After then T.After(10.1, function() if Q.atMerchant then pcall(Q.RepaintVendor) end end) end
    if stacked then -- sold in stacks
        for _ = 1, math.min(b.purchases, 20) do pcall(_G.BuyMerchantItem, b.index, 1) end
    else
        local left, maxS = b.qty, math.max(1, tonumber((pc(_G.GetMerchantItemMaxStack, b.index))) or 20)
        while left > 0 do local q = math.min(left, maxS); pcall(_G.BuyMerchantItem, b.index, q); left = left - q end
    end
    return b.cost
end
function Q.VendorList() return Q.VendorBuys(Q.MerchantRows(), Q.Shortfall()) end
local V
local function vendorPaint()
    if not V then return end
    local buys = Q.VendorList()
    V.buys = buys
    if #buys == 0 then V:Hide(); return end
    local M = ns.Market
    local total = 0
    for i, r in ipairs(V.rows) do
        local b = buys[i]
        if b then
            total = total + b.cost
            r.icon:SetTexture(ns.Compat.ItemIcon(b.id) or QMARK)
            local nm = (ns.Compat.ItemInfo(b.id)) or ("item:" .. b.id)
            r.line = string.format("%s x%.0f  %s", nm, b.qty, M and M.Coin and M.Coin(b.cost) or (b.cost .. "c"))
            r.text:SetText(r.line); r.b = b; r:Show()
        else r.b = nil; r:Hide() end
    end
    V.auto:SetText((vdb().vendorAuto and "|cff4CC26A[x]|r " or "[ ] ") .. L["Auto-buy at open"])
    V.title:SetText(string.format(L["Craft queue: %.0f to buy here"], #buys))
    V:Show()
end
local function vendorBuild()
    if V or not _G.CreateFrame or not TH or not _G.MerchantFrame then return V end
    V = TH.Panel(_G.MerchantFrame, TH.C.panel, TH.C.border)
    V:SetSize(220, 40 + 6 * 20 + 50); V:SetPoint("TOPLEFT", _G.MerchantFrame, "TOPRIGHT", 4, 0)
    V.title = TH.Heading(V, "", 12); V.title:SetPoint("TOPLEFT", 8, -8)
    V.rows = {}
    for i = 1, 6 do
        local r = _G.CreateFrame("Button", nil, V)
        r:SetSize(204, 18); r:SetPoint("TOPLEFT", 8, -28 - (i - 1) * 20)
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(16, 16); r.icon:SetPoint("LEFT", 0, 0)
        r.text = TH.Text(r, ""); r.text:SetPoint("LEFT", r.icon, "RIGHT", 4, 0); r.text:SetWidth(182); r.text:SetWordWrap(false)
        r:SetScript("OnClick", function(self) if self.b then Q.BuyRow(self.b); vendorPaint() end end) -- a click = a hardware event
        V.rows[i] = r
    end
    V.all = TH.Button(V, L["Buy all"], 90, function() for _, b in ipairs(V.buys or {}) do if Q.BuyRow(b) == false then break end end vendorPaint() end, true)
    V.all:SetPoint("BOTTOMLEFT", 8, 8)
    V.auto = TH.Button(V, "", 112, function() local d = vdb(); d.vendorAuto = not d.vendorAuto; vendorPaint() end, false, 18)
    V.auto:SetPoint("BOTTOMRIGHT", -6, 10)
    V.auto.tip = L["Opt-in: buy the queue's vendor reagents once when you open a merchant (Shift held skips; never 150 g or more)"]
    return V
end
Q.VendorStrip = function() return V end
Q.RepaintVendor = function() if V then vendorPaint() end end
local visit = {}
function Q.OnMerchant(shift)
    visit = {}
    if #Q.Items() == 0 or inCombat() then return end
    vendorBuild(); vendorPaint()
    local buys, why = Q.AutoBuy(visit, V and V.buys or Q.VendorList(), { on = vdb().vendorAuto, shift = shift, combat = inCombat() })
    if why == "cap" then print(L["TorporSim: the craft queue's vendor reagents cost 150 g or more: use Buy all"]) end
    for _, b in ipairs(buys or {}) do if Q.BuyRow(b) == false then break end end
    if buys then vendorPaint() end
end
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "BAG_UPDATE_DELAYED" }) do pcall(f.RegisterEvent, f, e) end
    local G = ns.Guard or function(_, fn) return fn end
    f:SetScript("OnEvent", G("Queue.Merchant", function(_, e)
        if e == "MERCHANT_CLOSED" then pending = {}; Q.atMerchant = false; if V then V:Hide() end return end
        if e == "BAG_UPDATE_DELAYED" then if V and Q.atMerchant then vendorPaint() end return end -- also brings a hidden strip back
        Q.atMerchant = true
        local shift = pc(_G.IsShiftKeyDown) and true or false -- read at open: Shift held skips this visit's auto-buy
        local T = _G.C_Timer -- the merchant's item ids load a moment after the show
        if type(T) == "table" and T.After then T.After(0.3, function() pcall(Q.OnMerchant, shift) end) else Q.OnMerchant(shift) end
    end))
end

-- /tsim queue: the paste box (the Import button routes TSIM-QUEUE1 here through ns.ImportPlan)
local U = ns.UI
if U and U.Slash then
    local old = U.Slash
    U.Slash = function(msg)
        if type(msg) == "string" and msg:gsub("^%s+", ""):gsub("%s+$", "") == "queue" then return U.ShowImport() end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = U.Slash end
end

---------------------------------------------------------------- John tools (F300): reads and safe actions; crafting is a prepared button
function Q.RegisterTools()
    local T = ns.Tools
    if not (T and T.Register) then return end
    T.Register("queue.status", { kind = "read", desc = "The craft queue: lines left, which profession window is open, where the queue shows (tab or beside)",
        returns = "{ lines, open, dock }", run = function()
            local ts = Q.Scan()
            return { lines = #Q.Items(), open = ts and ts.prof or false, dock = Q.Mode() } end })
    T.Register("queue.set_dock", { kind = "action", desc = "Show the craft queue as a tab of the profession window, or beside it",
        args = { mode = { type = "enum", values = { "tab", "beside" }, req = true } }, returns = "true",
        run = function(a) return Q.SetMode(a.mode) end })
    T.Register("queue.craft_next", { kind = "prepare", desc = "Prepare a Craft next button for the queue (one click crafts one batch)",
        run = function()
            if #Q.Items() == 0 then error("the queue is empty") end
            return { label = L["Craft next"], click = function() Q.CraftNext() end } end })
end
Q.RegisterTools()
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("PLAYER_LOGIN")
        f:SetScript("OnEvent", function() pcall(Q.RegisterTools) end) -- Tools.lua loads after this file; Register says "duplicate" on a second call
    end)
end
