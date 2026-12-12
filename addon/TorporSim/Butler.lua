-- TorporSim: "John's" page (owner 2026-12-09, a butler page after another addon's screenshots: patterns only, no code, text or art).
-- To-do: John's list of what to do with the bags: JOBS (class spells to train with the trainer and Take Me There, the crafting queue),
-- QUEST ITEMS, SELL (vendor pays more), AUCTION (net each after the cut and deposit), LOOK AT IT (upgrades, unpriced BoEs),
-- WAIT FOR A BETTER PRICE ("John says wait"), KEEP; GOLD GOALS (next class spells, next profession training, riding) covered in order.
-- Bags / Bank / Everyone: an icon grid of the characters' bags and banks as last seen (Chars.lua), grouped by what to do, filter chips,
-- search across characters with a list mode. Not a bag window (the owner uses Baganator); marks go onto Baganator's buttons through its
-- public corner-widget API (Baganator.API.RegisterCornerWidget), no Baganator code.
-- Reused: Sell.Classify / Sell.Row / Sell.EstDeposit and PriceRule.Suggest for the sell / auction / wait verdicts, Crafts.Data and
-- Crafts.Known for the profession training, Queue.Items for the crafting jobs, Chars for the alts. Pure rules tested in
-- tests/butler_test.lua with a fake client. Every client call under pcall; nothing is bought, sold or trained from here.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = {}
ns.Butler = B

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function low(s) return type(s) == "string" and s:lower() or "" end
local floor, max, min = math.floor, math.max, math.min
local G = 10000
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    c.butler = type(c.butler) == "table" and c.butler or {}
    return c.butler
end

---------------------------------------------------------------- sections (pure)
B.SECTIONS = { { "jobs", "Jobs" }, { "quest", "Quest items" }, { "sell", "Sell" }, { "auction", "Auction" }, { "mail", "Mail it" }, { "disenchant", "Disenchant" }, { "look", "Look at it" },
    { "wait", "Wait for a better price" }, { "keep", "Keep" }, { "dust", "Gathering dust" } }
B.LABEL = {}
for _, s in ipairs(B.SECTIONS) do B.LABEL[s[1]] = s[2] end

---------------------------------------------------------------- F383: the rule chain
-- The verdict is the first rule in John's chain that has an answer. Each rule is fixed (key, label, test); the chain keeps only their order
-- and on/off (TorporSimDB.john.rules). The gear-set and quest rules cannot be turned off (an open quest still needs the item), but can be
-- moved. A soulbound / hearthstone item (kind "hide") is never sold, banked or auctioned by any rule, wherever the chain puts it. The one
-- exception (F393, spec #15): a green or blue proven unusable for this class (soulboundUnusable, set only from the item table and never
-- for Keep, plan, reagent, quest, hearthstone, gear-set or bought-back items) may be sold to a vendor or disenchanted.
-- A rule returns a section key, "" (stop: nothing to do) or nil (no opinion, next rule).
B.LOCKED = { gearset = true, quest = true }
B.PINNED = { "gearset", "quest" } -- the first two entries of every chain, in this order
local function stop(f) return f.kind == "hide" end
-- F393: what the disenchant rules never decide for: gear set, quest, upgrade, reagent, plan, and an item you bought back (learned keep,
-- read here too, so the learned rule moved last or turned off does not open the way)
local function deProtected(f)
    if f.gearSet or f.quest or f.questNeed or f.questStart or f.upgrade or f.reagent or f.wanted then return true end
    return (f.learned or B.LearnedOf(f.id)) == "keep"
end
local RULE_FN = {
    gearset = function(f) if f.gearSet then return "keep" end end,
    quest = function(f) if f.quest or f.questNeed or f.questStart then return "quest" end end,
    upgrade = function(f) if f.upgrade then return "look" end end,
    learned = function(f)
        local l = f.learned or B.LearnedOf(f.id)
        if stop(f) then return end
        if l == "keep" then return "keep" end
        -- always sell / mail never beats the Keep list, a plan item, vendor food or a class reagent (those set f.kind)
        if (l == "sell" or l == "mail") and not f.kind then return l end
    end,
    kept = function(f) if f.kind and f.kind ~= "hide" then return "keep" end if stop(f) then return "" end end, -- class reagent, plan item, Keep, vendor food, removed (x)
    -- an item with f.kind (Keep list, plan item, class reagent, vendor food, soulbound) never gets a sell, auction, wait or look verdict,
    -- wherever the chain puts these rules and even when the kept rule is off
    -- F393. None of these three ever decides for an item that is kept, planned, reagent, in a gear set, a quest item or a possible upgrade,
    -- wherever the chain puts them: the guard is in the rule, not in the chain's order.
    soulbound = function(f)
        if not f.soulboundUnusable then return end
        if (f.kind and f.kind ~= "hide") or deProtected(f) then return end -- no opinion: kept / gear set / quest decide
        local de = f.deValue
        if (f.vendorTotal or 0) > 0 and (f.vendorTotal or 0) > (de or 0) then return "sell" end
        if de and de > 0 and not f.deNever then return f.deKnows and "disenchant" or "look" end
        if (f.vendorTotal or 0) > 0 then return "sell" end
    end,
    disenchanter = function(f)
        if f.kind or deProtected(f) then return end -- no opinion; kept / vendor / auction rules stop kept items
        if not f.deSet or f.deNever or f.bound then return end
        local worth = f.deBought or (f.deValue and f.deValue > 0 and f.deValue >= max(f.net or 0, f.vendorTotal or 0))
        if not worth then return end
        if f.deMe then if f.deKnows then return "disenchant" end return end
        if f.deTo and f.mailable then return "mail" end -- only a slot known to be unbound (a bound copy among several wins)
    end,
    deskill = function(f)
        if f.kind or deProtected(f) then return end
        if not (f.deSkillPoint and f.deValue and f.deValue > 0) or f.deNever or f.bound then return end
        if max(f.net or 0, f.vendorTotal or 0) <= 2 * f.deValue then return "disenchant" end
    end,
    wait = function(f) if f.kind then return "" end if f.wait then return "wait" end end,
    unpricedboe = function(f) if f.kind then return "" end if f.boe and not f.price then return "look" end end,
    vendor = function(f) if f.kind then return "" end if f.vendorBetter then return "sell" end end,
    auction = function(f) if f.kind then return "" end if f.price then return "auction" end end,
}
B.RULES = { "gearset", "quest", "upgrade", "learned", "soulbound", "kept", "disenchanter", "deskill", "wait", "unpricedboe", "vendor", "auction" }
B.RULE_LABEL = { gearset = "Items in a gear set", quest = "Quest items", upgrade = "Possible upgrades", learned = "What you taught John",
    soulbound = "Soulbound gear you can never wear", kept = "Kept items (reagents, plan items, Keep)", disenchanter = "Disenchant when it pays",
    deskill = "Greens for an Enchanting skill point", wait = "Wait for a better price", unpricedboe = "Binds-when-equipped without a price",
    vendor = "Vendor pays more", auction = "Auction" }
local function jdb(create)
    local d = _G.TorporSimDB
    if type(d) ~= "table" then if not create then return nil end d = {}; _G.TorporSimDB = d end
    if type(d.john) ~= "table" then if not create then return nil end d.john = {} end
    return d.john
end
local function rulesDB() local j = jdb(true); if type(j.rules) ~= "table" then j.rules = {} end return j.rules end
local VALID = {}
for _, k in ipairs(B.RULES) do VALID[k] = true end
-- the chain as saved, repaired: unknown or repeated keys dropped, missing rules appended in default order, locked rules never off
-- -> { order = {key...}, off = {[key] = true} }
function B.Chain()
    local j = jdb(false)
    local r = j and type(j.rules) == "table" and j.rules or {}
    local order, seen = {}, {}
    for _, k in ipairs(B.PINNED) do seen[k] = true; order[#order + 1] = k end -- gear set and quest always decide first
    for _, k in ipairs(type(r.order) == "table" and r.order or {}) do
        if type(k) == "string" and VALID[k] and not seen[k] then seen[k] = true; order[#order + 1] = k end
    end
    for _, k in ipairs(B.RULES) do if not seen[k] then order[#order + 1] = k end end
    local off = {}
    if type(r.off) == "table" then for k, v in pairs(r.off) do if v and VALID[k] and not B.LOCKED[k] then off[k] = true end end end
    return { order = order, off = off }
end
local function copyChain(c)
    local o = { order = {}, off = {} }
    for i, k in ipairs(c.order) do o.order[i] = k end
    for k in pairs(c.off) do o.off[k] = true end
    return o
end
local function saveChain(c, snapshot)
    local r = rulesDB()
    r.undo = snapshot
    r.order, r.off = c.order, c.off
end
-- move a rule up (step < 0) or down (step > 0); a big step goes to the end. false when it cannot move
-- where a rule would land after a move of step places, or nil when it cannot move (pinned, unknown, already at the end)
local function moveTarget(c, key, step)
    step = num(step)
    if not (VALID[key] and step and step ~= 0) or B.LOCKED[key] then return nil end
    local at
    for i, k in ipairs(c.order) do if k == key then at = i end end
    local to = max(#B.PINNED + 1, min(#c.order, at + (step > 0 and floor(step) or -floor(-step))))
    if to ~= at then return to, at end
end
function B.CanMove(key, step) return moveTarget(B.Chain(), key, step) ~= nil end
function B.RuleMove(key, step)
    local c = B.Chain()
    local to, at = moveTarget(c, key, step)
    if not to then return false end
    local snap = copyChain(c)
    table.remove(c.order, at); table.insert(c.order, to, key)
    saveChain(c, snap)
    return true
end
function B.RuleOff(key, off)
    if not VALID[key] or B.LOCKED[key] then return false end
    local c = B.Chain()
    if (c.off[key] and true or false) == (off and true or false) then return true end -- nothing changes: no save, undo stays
    local snap = copyChain(c)
    c.off[key] = off and true or nil
    saveChain(c, snap)
    return true
end
function B.RuleReset()
    local c = B.Chain()
    local same = next(c.off) == nil
    for i, k in ipairs(B.RULES) do if c.order[i] ~= k then same = false end end
    if same then return true end
    local snap = copyChain(c)
    saveChain({ order = (function() local o = {}; for i, k in ipairs(B.RULES) do o[i] = k end return o end)(), off = {} }, snap)
    return true
end
-- undo the last change to the chain (one step)
function B.RuleUndo()
    local j = jdb(false)
    local u = j and type(j.rules) == "table" and j.rules.undo
    if type(u) ~= "table" then return false end
    local r = j.rules
    r.order, r.off, r.undo = u.order, u.off, nil
    return true
end

-- f: an item's facts (B.Facts) -> section key | nil (nothing to do), and the key of the rule that decided. chain: B.Chain() unless given
function B.CategorizeWhy(f, chain)
    chain = chain or B.passChain or B.Chain()
    for _, k in ipairs(chain.order) do
        if not chain.off[k] then
            local r = RULE_FN[k](f)
            if r then return r ~= "" and r or nil, k end
        end
    end
end
-- run fn with the chain read once (a bag tint or to-do pass judges every stack: one read, not one per stack)
function B.WithChain(fn, ...)
    if B.passChain then return fn(...) end
    B.passChain = B.Chain()
    local r = { pcall(fn, ...) }
    B.passChain = nil
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2)
end
function B.Categorize(f, chain) return (B.CategorizeWhy(f, chain)) end

---------------------------------------------------------------- F383: learn from your choices (never applied silently)
-- TorporSimDB.john.learn = { on, kept = {[id]=true} (bought back), sold = {[id]=n}, mailed = {[id]={[to]=n}}, offered = {[id]=true},
-- pending = {[id]={kind="sell"|"mail", to}} (an offer waiting for your answer), always = {[id]=true}, mailRule = {[id]=to} (accepted offers) }
-- Everything stays on this computer; recipient names are never sent anywhere. The Keep list and your marks always win over what is learned.
B.LEARN_CAP, B.LEARN_NAMES = 500, 5 -- ids kept per table, recipients kept per item
local LEARN_KEYS = { "kept", "sold", "mailed", "offered", "pending", "always", "mailRule", "stamp" }
local function learnDB(create)
    local j = jdb(create)
    if not j then return nil end
    if type(j.learn) ~= "table" then if not create then return nil end j.learn = {} end
    local l = j.learn
    if create then
        if l.on == nil then l.on = true end
        for _, k in ipairs(LEARN_KEYS) do if type(l[k]) ~= "table" then l[k] = {} end end
        if type(l.clock) ~= "number" then l.clock = 0 end
    end
    return l
end
-- a touched id gets the newest stamp; past LEARN_CAP ids in one table the least recently touched ones go
local function touch(l, id) l.clock = l.clock + 1; l.stamp[id] = l.clock end
local function trim(l, tname)
    local t, n = l[tname], 0
    for _ in pairs(t) do n = n + 1 end
    while n > B.LEARN_CAP do
        local oldest, at
        for id in pairs(t) do local st = l.stamp[id] or 0; if not at or st < at then oldest, at = id, st end end
        t[oldest] = nil; n = n - 1
    end
end
local function trimAll(l)
    for _, k in ipairs({ "kept", "sold", "mailed", "offered", "pending", "always", "mailRule" }) do trim(l, k) end
    local n = 0
    for _ in pairs(l.stamp) do n = n + 1 end
    if n > B.LEARN_CAP * 2 then -- stamps of ids no table holds any more
        for id in pairs(l.stamp) do
            local used = false
            for _, k in ipairs({ "kept", "sold", "mailed", "offered", "pending", "always", "mailRule" }) do if l[k][id] ~= nil then used = true end end
            if not used then l.stamp[id] = nil end
        end
    end
end
-- a recipient as one key: no realm, lower case, at most 24 characters
local function normName(to)
    if type(to) ~= "string" then return nil end
    local n = to:match("^%s*([^%-%s]+)")
    return n and n ~= "" and n:lower():sub(1, 24) or nil
end
local function learning() local l = learnDB(false); return not l or l.on ~= false end
function B.LearnOn() return learning() end
function B.SetLearn(on) learnDB(true).on = on and true or false end
-- "keep" | "sell" | "mail", recipient | nil
function B.LearnedOf(id)
    local l = learnDB(false)
    if not l or l.on == false or not id then return nil end
    local k = type(l.kept) == "table" and l.kept or {}
    if k[id] then return "keep" end
    if type(l.mailRule) == "table" and l.mailRule[id] then return "mail", l.mailRule[id] end
    if type(l.always) == "table" and l.always[id] then return "sell" end
end
-- the merchant's buyback list gave item id back to you: keep it
function B.LearnBuyback(id)
    id = num(id)
    if not id or not learning() then return false end
    local l = learnDB(true)
    l.kept[id], l.always[id], l.mailRule[id], l.pending[id], l.sold[id] = true, nil, nil, nil, nil
    touch(l, id); trimAll(l)
    return true
end
local function offer(l, id, kind, to)
    if l.offered[id] then return nil end
    l.offered[id] = true
    l.pending[id] = { kind = kind, to = to }
    l.sold[id], l.mailed[id] = nil, nil -- the tally has done its job
    touch(l, id); trimAll(l)
    return { id = id, kind = kind, to = to }
end
-- you sold item id to a vendor by hand -> an offer table the second time (once per item), else nil. Nothing is changed by the offer.
function B.LearnSold(id)
    id = num(id)
    if not id or not learning() then return nil end
    local l = learnDB(true)
    if l.offered[id] then return nil end
    l.sold[id] = (num(l.sold[id]) or 0) + 1
    touch(l, id)
    local o
    if l.sold[id] >= 2 and not l.always[id] then o = offer(l, id, "sell") end
    trimAll(l)
    return o
end
-- you mailed item id to `to` by hand: the second time to the same character offers a mail rule
function B.LearnMailed(id, to)
    id = num(id)
    to = normName(to)
    if not id or not to or not learning() then return nil end
    local l = learnDB(true)
    if l.offered[id] then return nil end
    local m = type(l.mailed[id]) == "table" and l.mailed[id] or {}
    l.mailed[id] = m
    if m[to] == nil then
        local n = 0
        for _ in pairs(m) do n = n + 1 end
        if n >= B.LEARN_NAMES then return nil end -- a mailing habit, not a rule: stop counting new names for this item
    end
    m[to] = (num(m[to]) or 0) + 1
    touch(l, id)
    local o
    if m[to] >= 2 and l.mailRule[id] ~= to then o = offer(l, id, "mail", to) end
    trimAll(l)
    return o
end
function B.Offers()
    local l, out = learnDB(false), {}
    for id, o in pairs(l and type(l.pending) == "table" and l.pending or {}) do out[#out + 1] = { id = id, kind = o.kind, to = o.to } end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end
-- your answer to an offer: yes makes the rule, no drops it (and it is not offered again). false when there is no such offer
function B.OfferAnswer(id, yes)
    local l = learnDB(false)
    local o = l and type(l.pending) == "table" and l.pending[id]
    if not o then return false end
    l.pending[id] = nil
    if yes then
        l.kept[id] = nil
        if o.kind == "mail" then l.mailRule[id] = o.to else l.always[id] = true end
        touch(l, id); trimAll(l)
    end
    return true
end
-- "Forget my choices for this item": everything John learned about one item id
function B.Forget(id)
    local l = learnDB(false)
    if not l then return false end
    for _, k in ipairs(LEARN_KEYS) do if type(l[k]) == "table" then l[k][id] = nil end end
    return true
end
-- everything John learned, for every item (the on/off setting stays)
function B.ForgetAll()
    local l = learnDB(false)
    if not l then return false end
    for _, k in ipairs(LEARN_KEYS) do l[k] = {} end
    return true
end

-- hand mail: SendMail is post-hooked (hooksecurefunc) and the attachments are read there, but a letter only counts on MAIL_SEND_SUCCESS
-- (a failed one is no choice). Names of recipients stay in this computer's saved variables.
function B.OnSendMail(to, ids)
    B.sending = nil
    if type(to) ~= "string" or to == "" or type(ids) ~= "table" or #ids == 0 then return end
    B.sending = { to = to, ids = ids }
end
function B.OnMailSent()
    local s = B.sending
    B.sending = nil
    if not s then return end
    local done = {}
    for _, id in ipairs(s.ids) do
        if not done[id] then
            done[id] = true -- one letter is one choice per item, however many stacks
            if B.LearnMailed(id, s.to) then
                pcall(print, "|cffF0B938TorporSim:|r " .. string.format(L["You have mailed %s to the same character twice by hand. John can offer a mail rule: see John's page."], tostring(select(2, pc(_G.GetItemInfo, id)) or ("#" .. id))))
                if B.page and B.page.IsVisible and B.page:IsVisible() then pcall(B.page.Refresh, B.page) end
            end
        end
    end
end
function B.PageHidden() B.forgetAsk = nil end -- a half-made "forget" does not wait for the next visit
function B.OnMailFailed() B.sending = nil end
function B.HookMail()
    if B.mailHooked or type(_G.hooksecurefunc) ~= "function" or type(_G.SendMail) ~= "function" then return B.mailHooked and true or false end
    B.mailHooked = pcall(_G.hooksecurefunc, "SendMail", function(to)
        pcall(function()
            local ids = {}
            for i = 1, num(_G.ATTACHMENTS_MAX_SEND) or 12 do
                local lk = pc(_G.GetSendMailItemLink, i)
                local id = type(lk) == "string" and num(lk:match("item:(%d+)"))
                if id then ids[#ids + 1] = id end
            end
            B.OnSendMail(type(to) == "string" and to or nil, ids)
        end)
    end)
    return B.mailHooked and true or false
end

-- F085: the section with "gathering dust" (carried B.DUST_DAYS+ days and nothing else to do with it); Categorize never says dust
function B.Section(f) return f and (B.Categorize(f) or (f.stale and (not f.kind or f.kind == "hide") and not B.NEVER_BANK[f.id or 0] and "dust")) or nil end
-- the per-unit value John counts: what the vendor pays when it pays more, else the AH net
local function unit(f) return (f.vendorBetter and f.vendorTotal) or f.net or f.vendorTotal or 0 end
B.Unit = unit

-- Baganator mark: "sell" (vendor or AH), "upgrade", "keep"; nil for the rest
function B.MarkFor(f)
    if not f then return nil end
    if f.upgrade then return "upgrade" end
    local s = B.Section(f)
    if s == "dust" then return "dust" end
    if s == "sell" or s == "auction" then return "sell" end
    if s == "keep" then return "keep" end
end

-- entries {{id, n}} (ids may repeat) -> {[id] = n}, ids in first-seen order
local function sum(entries)
    local n, order = {}, {}
    for _, e in ipairs(entries) do
        if not n[e.id] then order[#order + 1] = e.id end
        n[e.id] = (n[e.id] or 0) + (num(e.n) or 1)
    end
    return n, order
end

-- the to-do sections: {[key] = {key, label, count, total, items = {{id, n, f, each, total}}}}, footer {items, total} (sell + auction)
function B.ToDo(entries, factsOf)
    local secs, foot = {}, { items = 0, total = 0 }
    for _, s in ipairs(B.SECTIONS) do secs[s[1]] = { key = s[1], label = s[2], count = 0, total = 0, items = {} } end
    local n, order = sum(entries)
    for _, id in ipairs(order) do
        local f = factsOf(id)
        local k = B.Section(f)
        if k then
            local each = (k == "sell") and (f.vendorTotal or 0) or unit(f)
            local it = { id = id, n = n[id], f = f, each = each, total = each * n[id] }
            local s = secs[k]
            s.items[#s.items + 1] = it; s.count = s.count + 1; s.total = s.total + it.total
            if k == "sell" or k == "auction" then foot.items = foot.items + n[id]; foot.total = foot.total + it.total end
        end
    end
    for _, s in pairs(secs) do table.sort(s.items, function(a, b) if a.total ~= b.total then return a.total > b.total end return a.id < b.id end) end
    return secs, foot
end

---------------------------------------------------------------- gold goals (pure)
-- goals {{cost, ...}} in order; each is covered only after the ones before it. -> goals with need (cumulative), have (0..cost),
-- toGo, ready; met count
function B.Goals(purse, goals)
    purse = num(purse) or 0
    local cum, met = 0, 0
    for _, g in ipairs(goals) do
        local c = num(g.cost) or 0
        g.need = cum + c
        g.have = max(0, min(c, purse - cum))
        g.ready = purse >= g.need
        g.toGo = max(0, g.need - purse)
        if g.ready then met = met + 1 end
        cum = g.need
    end
    return goals, met
end
function B.GoalText(g, coin) return g.ready and ("|cff4CC26A" .. L["Ready"] .. "|r") or string.format(L["%s to go"], coin(g.toGo)) end

-- class trainer services {{name, rank, level, cost}} -> now {n, cost} (level <= level), next {level, n, cost} | nil
function B.SpellsToTrain(services, level)
    level = num(level) or 1
    local now, nl = { n = 0, cost = 0 }, nil
    for _, s in ipairs(services or {}) do
        local lv = num(s.level) or 0
        if lv <= level then now.n, now.cost = now.n + 1, now.cost + (num(s.cost) or 0)
        elseif not nl or lv < nl then nl = lv end
    end
    local nx
    if nl then
        nx = { level = nl, n = 0, cost = 0 }
        for _, s in ipairs(services) do if num(s.level) == nl then nx.n, nx.cost = nx.n + 1, nx.cost + (num(s.cost) or 0) end end
    end
    return now, nx
end
local function plural(n, one, many) return n == 1 and L[one] or L[many] end
local QMARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local function coin(c) local M = ns.Market; return M and M.Coin and M.Coin(floor((num(c) or 0) + 0.5)) or (tostring(c) .. "c") end
function B.SpellGoal(services, level)
    local now, nx = B.SpellsToTrain(services, level)
    if now.n > 0 then return { key = "spells", label = L["Next class spells to train"], n = now.n, cost = now.cost, level = num(level),
        detail = string.format(plural(now.n, "%d spell you can train now", "%d spells you can train now"), now.n) } end
    if nx then return { key = "spells", label = L["Next class spells to train"], n = nx.n, cost = nx.cost, level = nx.level,
        detail = string.format(plural(nx.n, "%d spell at level %d", "%d spells at level %d"), nx.n, nx.level) } end
end

-- a recipe known by this character: Crafts' own matcher (spell id, made item id, name)
local function knows(known, rec)
    local CB = ns.Crafts
    return CB and CB.WhoKnows and CB.WhoKnows(known, rec) == "" or false
end
-- the next training of one profession: the next rank (Crafts data ranks {name, cap, fee, min, level}) and the trainer recipes not yet
-- learned up to the current skill. sk {skill, max}; known: Crafts.Known()[prof]. -> goal | nil
function B.ProfGoal(pname, pd, sk, known, level)
    if type(pd) ~= "table" or type(sk) ~= "table" then return nil end
    local skill, cap = num(sk.skill) or 0, num(sk.max) or 0
    local rank
    for _, r in ipairs(pd.ranks or {}) do if (num(r.cap) or 0) > cap then rank = r; break end end
    local n, fees = 0, 0
    for _, rec in ipairs(pd.recipes or {}) do
        if rec.src == "trainer" and (num(rec.req) or 1) <= skill and not knows(known, rec) then n, fees = n + 1, fees + (num(rec.fee) or 0) end
    end
    if not rank and n == 0 then return nil end
    local label
    if rank and n > 0 then label = string.format(plural(n, "%s %s and %d recipe", "%s %s and %d recipes"), L[rank.name], L[pname], n)
    elseif rank then label = string.format("%s %s", L[rank.name], L[pname])
    else label = string.format(plural(n, "%d %s recipe", "%d %s recipes"), n, L[pname]) end
    local detail
    if rank and skill < (num(rank.min) or 0) then detail = string.format(L["at skill %d"], rank.min)
    elseif rank and (num(level) or 60) < (num(rank.level) or 0) then detail = string.format(L["at level %d"], rank.level) end
    return { key = "prof:" .. pname, label = label, cost = (rank and num(rank.fee) or 0) + fees, recipes = n, rank = rank, detail = detail }
end

-- WoW Forever riding (site/data/ai-forever.json topics#90, #93, #127: Method, Warcraft Tavern, MeinMMO): one Riding skill from your
-- race's riding trainer; Apprentice at 40 = 100g (your race's first mount included), Journeyman at 60 = 1,000g. Honored with your
-- home faction: 10% off the training (Bartering does not apply to training).
B.RIDING = { { name = "Apprentice Riding", spell = 33388, level = 40, cost = 100 * G }, { name = "Journeyman Riding", spell = 33391, level = 60, cost = 1000 * G } }
-- known {[spell id] = true}; honored: the home-faction discount -> goal | nil
function B.RidingGoal(level, known, honored)
    for _, r in ipairs(B.RIDING) do
        if not (known or {})[r.spell] then
            return { key = "riding", label = string.format(L["%s at level %d"], L[r.name], r.level), cost = floor(r.cost * (honored and 0.9 or 1)),
                away = max(0, r.level - (num(level) or 1)), level = r.level }
        end
    end
end

-- the riding goal's link to the Gear tab's Reputation mounts: your race's city, else (a race without a city mount) every mount faction
-- -> { label, onClick } | nil
function B.MountLink()
    local A = ns.Armory
    if not (A and A.OpenMount and A.MyMountFaction) then return nil end
    local race = select(2, pc(_G.UnitRace, "player"))
    local f = A.MyMountFaction(race)
    if f then return { L["Mounts"], function() A.OpenMount(f.i[1] and f.i[1].id) end } end
    return { L["Mounts (Exalted)"], function() A.OpenMount(nil) end }
end

---------------------------------------------------------------- quest needs (pure)
-- quests {{title, objectives = {{text, have, need, done}}}} -> {[item name, lower case] = {title, more}}
function B.QuestNeeds(quests)
    local out = {}
    for _, q in ipairs(quests or {}) do
        for _, o in ipairs(q.objectives or {}) do
            local text = tostring(o.text or "")
            local h, n = text:match("(%d+)%s*/%s*(%d+)")
            local have, need = num(o.have) or num(h) or 0, num(o.need) or num(n) or 0
            local name = text:gsub("%d+%s*/%s*%d+", ""):gsub(":", ""):match("^%s*(.-)%s*$")
            if not o.done and need > have and name ~= "" then out[low(name)] = { title = q.title, more = need - have } end
        end
    end
    return out
end

---------------------------------------------------------------- bags overview (pure)
-- chars: TorporSimDB.chars; view "bags" | "bank" (this character) | "all" -> {{id, n, char, key, where}}
function B.Entries(chars, view, me)
    local out = {}
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        if type(e) == "table" and (view == "all" or k == me) then
            local who = e.name or tostring(k):match("^[^-]+") or k
            local function add(list, where)
                for _, x in ipairs(type(list) == "table" and list or {}) do
                    local id = type(x) == "table" and num(x[1])
                    if id then out[#out + 1] = { id = id, n = num(x[2]) or 1, char = who, key = k, where = where } end
                end
            end
            if view ~= "bank" then add(e.bags, "bags") end
            if view ~= "bags" then add(e.bank, "bank") end
        end
    end
    return out
end
-- list mode: one row per item and character (bags and bank summed), names containing q (any case); sorted by name, then character
function B.Search(entries, q, nameOf)
    q = low(q)
    local by, rows = {}, {}
    for _, e in ipairs(entries) do
        local name = nameOf(e.id) or ("item:" .. e.id)
        if q == "" or low(name):find(q, 1, true) then
            local k = e.id .. "\0" .. tostring(e.key or e.char)
            local r = by[k]
            if not r then r = { id = e.id, n = 0, char = e.char, name = name }; by[k] = r; rows[#rows + 1] = r end
            r.n = r.n + (num(e.n) or 1)
        end
    end
    table.sort(rows, function(a, b) if a.name ~= b.name then return a.name < b.name end return tostring(a.char) < tostring(b.char) end)
    return rows
end

B.CHIPS = { { "upgrade", "Upgrades" }, { "tosell", "To sell" }, { "crafts", "For my crafts" }, { "goals", "For my goals" }, { "gear", "Gear" },
    { "boe", "Binds when worn" }, { "mats", "Materials" }, { "quest", "Quest" }, { "food", "Food" }, { "over1g", "Worth over 1g" }, { "auction", "On auction" } }
-- does item f (n of it) pass chip key
function B.Chip(key, f, n)
    local s = B.Categorize(f)
    if key == "upgrade" then return f.upgrade and true or false
    elseif key == "tosell" then return s == "sell" or s == "auction"
    elseif key == "crafts" then return f.reagent and true or false
    elseif key == "goals" then return (f.wanted or f.questNeed) and true or false
    elseif key == "gear" then return f.cls == 2 or f.cls == 4
    elseif key == "boe" then return f.boe and true or false
    elseif key == "mats" then return f.cls == 7 or f.cls == 5
    elseif key == "quest" then return s == "quest"
    elseif key == "food" then return f.food and true or false
    elseif key == "over1g" then return unit(f) * (num(n) or 1) >= G
    elseif key == "auction" then return f.onAuction and true or false end
    return false
end
-- grid groups by what to do (the to-do order, then everything else); chips {[key] = true}: an item passes when it matches any of them
function B.Grid(entries, factsOf, chips)
    local any = next(chips or {}) ~= nil
    local n, order = sum(entries)
    local groups, byKey = {}, {}
    for _, s in ipairs(B.SECTIONS) do if s[1] ~= "jobs" then byKey[s[1]] = { key = s[1], label = s[1] == "quest" and L["Quest items"] or L[s[2]], items = {} }; groups[#groups + 1] = byKey[s[1]] end end
    byKey.other = { key = "other", label = L["Everything else"], items = {} }; groups[#groups + 1] = byKey.other
    for _, id in ipairs(order) do
        local f = factsOf(id) or {}
        local ok = not any
        if any then for k in pairs(chips) do if B.Chip(k, f, n[id]) then ok = true; break end end end
        if ok then
            local g = byKey[B.Section(f) or "other"]
            g.items[#g.items + 1] = { id = id, n = n[id], f = f }
            g.total = (g.total or 0) + unit(f) * n[id]
        end
    end
    local out = {}
    for _, g in ipairs(groups) do if #g.items > 0 then out[#out + 1] = g end end
    return out
end

-- where an item is, for a planned move: {{key, name, place, n}} per character and place, most first
function B.Sources(entries, id)
    local by, out = {}, {}
    for _, e in ipairs(entries) do
        if e.id == id then
            local k = tostring(e.key) .. ":" .. e.where
            local s = by[k]
            if not s then s = { key = e.key, name = e.char, place = e.where, n = 0 }; by[k] = s; out[#out + 1] = s end
            s.n = s.n + (num(e.n) or 1)
        end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.key) .. a.place < tostring(b.key) .. b.place end)
    return out
end

-- bag-slot sized cells (owner 2026-12-09: "very small"): 40 px icons, 4 px apart; columns that fit a width
B.CELL, B.GAP = 40, 4
function B.Cols(w) return max(1, floor(((num(w) or 0) + B.GAP) / (B.CELL + B.GAP))) end
-- "Auction 6 · ~ 4g 20s" (no total when the group has no value)
function B.GroupHead(g, coin)
    local t = string.format("%s %d", g.label, #g.items)
    if (g.total or 0) > 0 then t = t .. " · ~ " .. coin(g.total) end
    return t
end
-- John's verdict and reason for the tooltip
function B.Verdict(f, coin)
    local s, rule = B.CategorizeWhy(f)
    if rule == "gearset" then return string.format(L["Keep: in your gear set %s"], tostring(f.gearSet))
    elseif rule == "learned" then
        if s == "keep" then return L["Keep: you bought it back"] end
        if s == "mail" then return string.format(L["Mail to %s: you taught John this"], tostring(select(2, B.LearnedOf(f.id)) or "?")) end
        return L["Sell to a vendor: you taught John this"]
    elseif rule == "soulbound" and s == "sell" then return string.format(L["Sell to a vendor: soulbound, you can never wear it (it pays %s)"], coin(f.vendorTotal or 0))
    elseif rule == "soulbound" and s == "look" then return L["Look at it: soulbound, you can never wear it, and this character cannot disenchant"]
    end
    if s == "quest" then
        return f.questNeed and string.format(L["Quest: %s needs %d more"], f.questNeed.title, f.questNeed.more) or (f.questStart and L["Quest: starts a quest"]) or L["Quest: quest item"]
    elseif s == "look" then
        return f.upgrade and string.format(L["Look at it: possible upgrade (+%.1f)"], f.gain or 0) or L["Look at it: binds when equipped, no auction price yet"]
    elseif s == "keep" then return string.format(L["Keep: %s"], f.why or L["marked Keep"])
    elseif s == "wait" then
        local avg, lo = num(f.avg), num(f.lowest)
        if avg and lo and avg > 0 then return string.format(L["Wait: price is %d%% below average"], floor((1 - lo / avg) * 100 + 0.5)) end
        return L["Wait for a better price"]
    elseif s == "sell" then
        if f.net then return string.format(L["Sell to a vendor: it pays %s, the auction about %s"], coin(f.vendorTotal), coin(f.net)) end
        return string.format(L["Sell to a vendor: %s each"], coin(f.vendorTotal))
    elseif s == "auction" then return string.format(L["Auction: you get about %s each"], coin(f.net or f.price))
    elseif s == "disenchant" then
        if rule == "deskill" then return string.format(L["Disenchant: a skill point for your Enchanting, worth about %s"], coin(f.deValue or 0)) end
        if rule == "soulbound" then return string.format(L["Disenchant: soulbound, you can never wear it (breaking %s, vendor %s)"], coin(f.deValue or 0), coin(f.vendorTotal or 0)) end
        return f.deBought and L["Disenchant: you bought it to disenchant"] or string.format(L["Disenchant: breaking pays about %s, selling %s"], coin(f.deValue or 0), coin(max(f.net or 0, f.vendorTotal or 0)))
    elseif s == "mail" then return string.format(L["Mail to %s: your disenchanter"], tostring(B.MailTo(f) or "?")) end
    return L["Nothing to do"]
end
-- right-click on a grid item: "vendor" (Sell item, merchant open), "post" (Auction item, auction house open), else nil
function B.ClickAction(f, env)
    local s = B.Categorize(f)
    if s == "sell" and env.merchant then return "vendor" end
    if s == "auction" and env.ah then return "post" end
end

-- groups flowed left to right and wrapped (owner 2026-12-09: fit the bags without scrolling): a group is its header line plus its icons;
-- the icons shrink 40 -> 34 -> 30 px only when the groups do not fit h; it scrolls only when even 30 px does not fit.
-- groups {{label, items, closed}} -> {cell, places = {{g, x, y, w, h, cols, rows}}, height, fits}
B.SIZES, B.HEAD_H, B.HGAP, B.VGAP = { 40, 34, 30 }, 16, 14, 6
function B.HeadW(g) return #tostring(g.label or "") * 6 + 70 end -- the label, its count and value (a rough width; the font is small)
function B.Flow(groups, w, h, sizes)
    sizes = sizes or B.SIZES
    w, h = num(w) or 600, num(h) or 300
    local out
    for si, c in ipairs(sizes) do
        local step = c + B.GAP
        local maxCols = max(1, floor((w + B.GAP) / step))
        local x, y, shelf, places = 0, 0, 0, {}
        for _, g in ipairs(groups) do
            local n = g.closed and 0 or #g.items
            local cols = max(1, min(n, maxCols))
            local rows = n > 0 and math.ceil(n / cols) or 0
            local gw = min(w, max(B.HeadW(g), n > 0 and cols * step - B.GAP or 0))
            local gh = B.HEAD_H + rows * step
            if x > 0 and x + gw > w then x, y, shelf = 0, y + shelf + B.VGAP, 0 end
            places[#places + 1] = { g = g, x = x, y = y, w = gw, h = gh, cols = cols, rows = rows }
            x, shelf = x + gw + B.HGAP, max(shelf, gh)
        end
        out = { cell = c, places = places, height = y + shelf, fits = y + shelf <= h }
        if out.fits or si == #sizes then return out end
    end
    return out
end

-- the shopping list split: the writ plan's lines (the writs and the items they ask for) and the rest
function B.SplitShopping(lines, writs)
    local isW = {}
    for _, w in ipairs(writs or {}) do isW[w.id] = true; isW[w.ask] = true end
    local wl, other = {}, {}
    for _, l in ipairs(lines or {}) do if isW[l.id] and l.note == L["Craftsman's Writs"] then wl[#wl + 1] = l else other[#other + 1] = l end end
    return wl, other
end
-- today's writs from the writ plan: each writ once a day, none already turned in today; cost = the writ + what it asks for, one each
function B.WritsToday(wl, writs, done, priceOf)
    local inPlan, out = {}, { n = 0, cost = 0, items = {} }
    for _, l in ipairs(wl) do inPlan[l.id] = true end
    for _, w in ipairs(writs or {}) do
        if inPlan[w.id] and not (done or {})[w.id] then
            out.n = out.n + 1
            out.cost = out.cost + (num(priceOf(w.id)) or 0) + (num(priceOf(w.ask)) or 0)
            out.items[#out.items + 1] = w
        end
    end
    return out
end
-- one row for the rest: items still to buy, their cost, how many John says wait for. toBuy(line) -> n; adviceOf(id); priceOf(id)
function B.ShoppingSummary(lines, toBuy, adviceOf, priceOf)
    local out = { n = 0, cost = 0, wait = 0 }
    for _, l in ipairs(lines or {}) do
        local n = num(toBuy(l)) or 0
        if n > 0 then
            out.n = out.n + 1
            out.cost = out.cost + n * (num(priceOf(l.id)) or 0)
            local a = adviceOf(l.id)
            if a and a.verdict == "wait" then out.wait = out.wait + 1 end
        end
    end
    return out
end
-- at most cap job rows, then "Show N more" (expanded: all)
function B.CapJobs(jobs, cap, all)
    if all or #jobs <= cap then return jobs end
    local out = {}
    for i = 1, cap do out[i] = jobs[i] end
    out[#out + 1] = { more = #jobs - cap, text = string.format(L["Show %d more"], #jobs - cap) }
    return out
end

-- F055: one job per character whose letters with items or gold expire within 72 h (list from Chars.ExpiringMail, soonest first)
function B.MailJobs(list, nowT)
    local C, out = ns.Chars, {}
    for _, x in ipairs(type(list) == "table" and list or {}) do
        local left = C and C.Left and C.Left((num(x.soon) or nowT) - nowT) or "?"
        local what = string.format(plural(x.n, "%.0f letter", "%.0f letters"), x.n)
        out[#out + 1] = { icon = "Interface\\Icons\\INV_Letter_15",
            text = x.mine and string.format(L["Your mail expires in %s: %s"], left, what) or string.format(L["Mail on %s expires in %s: %s"], x.name, left, what),
            sub = x.mine and L["Open a mailbox and take the items and gold"] or string.format(L["Log in on %s and open a mailbox"], x.name) }
    end
    return out
end

---------------------------------------------------------------- F085 (pure): disposition tint, low space, gathering dust, bag jobs, deposit plan
-- the tint per section on the game's bag buttons (the Baganator marks' colours); quest items and "nothing to do" keep the game's look
B.TINT = { sell = "F0B938", auction = "F0B938", disenchant = "B07CF0", wait = "FF9F1C", look = "4CC26A", keep = "3FA7FF", dust = "9AA0AD" }
B.TINT_A = 0.3
function B.TintFor(f)
    local h = B.TINT[B.Section(f) or ""]
    if h then return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, B.TINT_A } end
end
-- free plain slots of total -> "full" | "low" (under 10 % free) | nil
function B.SpaceLevel(free, total)
    free, total = num(free) or 0, num(total) or 0
    if total <= 0 then return nil end
    if free <= 0 then return "full" end
    if free < total * 0.1 then return "low" end
end
-- first seen per item id ({[id] = time}): ids carried now keep their time (new ones get now), ids gone are dropped. An empty scan
-- (the bags not loaded yet at login) drops nothing.
B.DUST_DAYS = 14
function B.Seen(seen, ids, nowT)
    if #ids == 0 then return seen end
    local here = {}
    for _, id in ipairs(ids) do here[id] = true; seen[id] = seen[id] or nowT end
    for id in pairs(seen) do if not here[id] then seen[id] = nil end end
    return seen
end
function B.Stale(since, nowT) return (num(since) and num(nowT) and nowT - since >= B.DUST_DAYS * 86400) or false end
-- the bag jobs on top of the to-do: the space warning, then "Open N items" (opens {{id, n, name, icon}}) with its one-per-click button
function B.BagJobs(free, total, opens)
    local jobs, lv = {}, B.SpaceLevel(free, total)
    if lv == "full" then
        jobs[#jobs + 1] = { icon = "Interface\\Icons\\INV_Misc_Bag_10", text = "|cffD92B2B" .. L["Your bags are full"] .. "|r",
            sub = L["Sell, bank or open something"] }
    elseif lv == "low" then
        jobs[#jobs + 1] = { icon = "Interface\\Icons\\INV_Misc_Bag_10", text = "|cffFF9F1C" .. string.format(plural(free, "Bags nearly full: %d slot free", "Bags nearly full: %d slots free"), free) .. "|r",
            sub = L["Sell, bank or open something"] }
    end
    local n, names = 0, {}
    for _, o in ipairs(opens or {}) do n = n + (num(o.n) or 1); if #names < 3 then names[#names + 1] = o.name or ("item:" .. o.id) end end
    if n > 0 then
        jobs[#jobs + 1] = { icon = opens[1].icon or "Interface\\Icons\\INV_Misc_Bag_10", text = string.format(plural(n, "Open %d item", "Open %d items"), n) .. ": " .. table.concat(names, ", "),
            sub = L["One per click"], btn = L["Open next"], onBtn = function() B.OpenNext(); if B.page then B.page:Refresh() end end }
    end
    return jobs
end
-- the to-do groups that get a "To bank" button (quest items and Keep stay on you)
B.DEPOSIT = { sell = true, auction = true, wait = true, look = true, dust = true }
-- never banked, never "gathering dust" (spec bank-transfer 4.1): the Hearthstone and the vanilla profession tools
-- ponytail: id list, not ItemSparse TotemCategoryID / fishing-pole subclass 20; widen when Forever adds tools
B.NEVER_BANK = { [6948] = true, [2901] = true, [7005] = true, [5956] = true, [6219] = true, [10498] = true, [4471] = true, [9149] = true,
    [6218] = true, [6339] = true, [11130] = true, [11145] = true, [16207] = true,
    [6256] = true, [6365] = true, [6366] = true, [6367] = true, [12225] = true, [19022] = true, [19970] = true }
-- stacks {{bag, slot, id, count}} of group key (sectionOf(id)) to move; keepOne: the biggest stack of each id stays
function B.DepositPlan(stacks, sectionOf, key, keepOne)
    local best, out = {}, {}
    if keepOne then for _, s in ipairs(stacks) do local b = best[s.id]; if not b or s.count > b.count then best[s.id] = s end end end
    for _, s in ipairs(stacks) do
        if not B.NEVER_BANK[s.id] and best[s.id] ~= s and sectionOf(s.id) == key then out[#out + 1] = s end
    end
    return out
end

---------------------------------------------------------------- client reads
local function info(id) local CP = ns.Compat; if CP and CP.ItemInfo then return CP.ItemInfo(id) end end
local function meKey() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end
local function level() return num(pc(_G.UnitLevel, "player")) or 1 end

-- quest log -> {{title, objectives}}
function B.ReadQuests()
    local CP, out = ns.Compat, {}
    if not (CP and CP.NumQuestLogEntries) then return out end
    for i = 1, min(CP.NumQuestLogEntries() or 0, 60) do
        local title, _, header, id = CP.QuestLogEntry(i)
        if title and not header then out[#out + 1] = { title = title, objectives = CP.QuestObjectives(i, id) } end
    end
    return out
end
-- reagents of the recipes this character knows (Crafts data + Crafts.Known)
local function reagentSet()
    local set, CB = {}, ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    local known = CB and CB.Known and pc(CB.Known)
    if not (data and known) then return set end
    for pname, pd in pairs(data.profs or {}) do
        local k = known[pname]
        if k then for _, rec in ipairs(pd.recipes or {}) do
            if CB.WhoKnows(k, rec) == "" then for i = 1, #(rec.r or {}), 2 do local id = num(rec.r[i]); if id then set[id] = true end end end
        end end
    end
    return set
end
-- what is on the auction house: the owned list while it is open, else as last seen
local function onAuction()
    local c, T = cdb(), ns.AuctionTools
    if ns.AH and ns.AH.open and T and T.Owned then
        local set = {}
        for _, a in ipairs(pc(T.Owned) or {}) do set[a.id] = true end
        c.onAuction = set
    end
    return type(c.onAuction) == "table" and c.onAuction or {}
end

-- the shared context for B.Facts: Sell's classify context plus the AH key, cut, wait threshold, quest needs, reagents, auctions
function B.Context()
    local S, M = ns.Sell, ns.Market
    local sc = type(_G.TorporSimCharDB) == "table" and type(_G.TorporSimCharDB.sell) == "table" and _G.TorporSimCharDB.sell or {}
    local LV = ns.Level
    local _, cls = pc(_G.UnitClass, "player")
    local key = S and S.AHKey and S.AHKey() or "Alliance"
    return { class = LV and LV.PlayerClass and (LV.Real and LV.Real(LV.PlayerClass) or LV.PlayerClass()) or low(cls), keep = sc.keep or {}, skip = sc.skip or {},
        vendorSeen = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.vendorSeen or {},
        wanted = function(id) return ns.Wanted and pc(ns.Wanted, id) ~= nil or false end,
        key = key, cut = M and M.Cut and M.Cut(key) or 0.05, waitPct = num(sc.waitPct) or 15,
        needs = B.QuestNeeds(B.ReadQuests()), reagents = reagentSet(), onAuction = onAuction(), now = num(pc(_G.time)),
        de = ns.Disenchant and ns.Disenchant.Route and ns.Disenchant.Route() or nil, -- F393: the disenchanter, once per pass
        dePrice = M and M.Price and function(pid) return M.Price(pid) end or nil }
end
-- F393: the disenchant facts of one item: deValue (per unit, the table or my own results at the AH price), deSet / deMe / deTo / deKnows
-- (the disenchanter), deNever, deBought, deSkillPoint (a green that can raise my Enchanting), soulboundUnusable (bound, the item table
-- knows it and this class can never wear it, and nothing else claims it: not Keep, plan, reagent, quest, hearthstone or a gear set)
function B.DisenchantFacts(id, ctx, i)
    local out, D, de = {}, ns.Disenchant, ctx.de
    if not (D and de) then return out end
    out.deSet, out.deMe, out.deTo, out.deKnows = de.set or nil, de.me or nil, de.to, de.knows or nil
    out.deNever = D.Never(id) or nil
    out.deBought = D.Marked(id) or nil
    if i.quality and i.quality >= 2 and i.quality <= 3 and (i.cls == 2 or i.cls == 4) then
        local parts = D.Breaks(i.ilvl, i.quality, i.cls)
        out.deValue = parts and D.Value(parts, ctx.dePrice) or nil
        if out.deValue and i.quality == 2 and de.knows and de.skillOn and de.skill and D.Band(de.skill) then out.deSkillPoint = true end
    end
    if i.bound and not i.quest and i.quality and i.quality >= 2 and i.quality <= 3 and (i.cls == 2 or i.cls == 4) then -- green or blue only, until CanEverUse is verified in game
        local S, LV = ns.Sell, ns.Level
        if S and LV and LV.CanEverUse and not S.HEARTH[id] and not (ctx.reagents or {})[id]
            and not S.Classify({ id = id, bound = false, quest = false }, ctx) and LV.CanEverUse(id) == false then out.soulboundUnusable = true end
    end
    return out
end
-- who a mail verdict goes to: what you taught John, else the disenchanter
function B.MailTo(f) return (select(2, B.LearnedOf(f.id))) or f.deTo end
local function upgradeGain(id)
    local gain = ns.Wanted and pc(ns.Wanted, id) and ns.Delta and pc(ns.Delta, id)
    if not gain and ns.Level and ns.Level.UpgradeGain then gain = pc(ns.Level.UpgradeGain, id) end
    return num(gain)
end
-- one item's facts, per unit. extra = {bound, quest, questStart} from the bag slot. The verdict is Sell's: Classify, PriceRule.Suggest, Row.
function B.Facts(id, ctx, extra)
    extra = extra or {}
    local S, R = ns.Sell, ns.PriceRule
    local name, link, quality, ilvl, _, _, _, _, _, icon, sell, cls, sub, bind = info(id)
    if not (name and icon) and ns.Panels and ns.Panels.GetItem then -- not cached yet (the bank before it is opened): icon by id, the item cache
        local n, lk, ic, q = ns.Panels.GetItem(id)
        name, link, icon, quality = name or n, link or lk, icon or ic, quality or q
    end
    local it = { id = id, qty = 1, name = name, vendor = num(sell) or 0, bound = extra.bound, quest = extra.quest or num(cls) == 12, food = num(cls) == 0 and num(sub) == 5 }
    local kind, why = S.Classify(it, ctx)
    local s = R and R.Suggest and select(2, R.Suggest(id, ctx.key)) or {}
    local r = S.Row(it, s, { cut = ctx.cut, depUnit = S.EstDeposit(it.vendor, 1, 2, ctx.key), waitPct = ctx.waitPct })
    local gain = upgradeGain(id)
    local mailable = extra.slot and not extra.bound and not extra.anyBound and not (extra.quest or it.quest) and num(bind) ~= 1 and num(bind) ~= 4 or nil
    local de = B.DisenchantFacts(id, ctx, { quality = num(quality), ilvl = num(ilvl), cls = num(cls), bound = extra.bound, quest = it.quest, kind = kind })
    local f = { id = id, name = name, link = link, icon = icon, quality = num(quality), cls = num(cls), bind = num(bind), kind = kind, why = why,
        wait = r.wait or nil, vendorBetter = r.vendorBetter or nil, price = r.price, net = r.net, vendorTotal = r.vendorTotal, avg = r.avg, lowest = r.lowest,
        upgrade = (gain and gain > 0) or nil, gain = gain, boe = (num(bind) == 2 and not extra.bound) or nil, bound = extra.bound,
        quest = it.quest or nil, questStart = extra.questStart, questNeed = name and (ctx.needs or {})[low(name)] or nil, food = it.food or nil,
        reagent = (ctx.reagents or {})[id], wanted = ctx.wanted and ctx.wanted(id) or nil, onAuction = (ctx.onAuction or {})[id],
        stale = B.Stale(extra.since, ctx.now) or nil,
        gearSet = ns.GearSets and ns.GearSets.SetOf and pc(ns.GearSets.SetOf, id) or nil }
    for k, v in pairs(de) do f[k] = v end
    f.mailable = mailable
    if f.soulboundUnusable and (f.gearSet or f.reagent or f.wanted or f.upgrade) then f.soulboundUnusable = nil end
    return f
end

-- this character's bags, live -> entries {{id, n}}, slot extras {[id] = {bound, quest, questStart, open, since}}, free and total
-- plain slots (a profession or soul bag is no room), and the first-seen times kept (F085 gathering dust)
local function lockbox(id) local TT = ns.Tooltip; return TT and TT.LOCKBOX and TT.LOCKBOX[id] end
function B.ReadBags()
    local CC, entries, extra, free, total = _G.C_Container, {}, {}, 0, 0
    for _, b in ipairs(ns.BagIDs()) do
        local fr, fam = pc(CC and CC.GetContainerNumFreeSlots or _G.GetContainerNumFreeSlots, b)
        local n = num(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0
        if (num(fam) or 0) == 0 then free, total = free + (num(fr) or 0), total + n end
        for s = 1, n do
            local d = pc(CC and CC.GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id then
                entries[#entries + 1] = { id = id, n = num(d.stackCount) or 1 }
                local x = extra[id] or { bound = true, slot = true }
                extra[id] = x
                if d.isBound then x.anyBound = true else x.bound = nil end
                if d.hasLoot and not lockbox(id) then x.open = true end
                local q = pc(CC.GetContainerItemQuestInfo, b, s)
                if type(q) == "table" and (q.isQuestItem or q.questID) then
                    x.quest = true
                    if q.questID and not q.isActive then x.questStart = true end
                end
            end
        end
    end
    local ids = {}
    for _, e in ipairs(entries) do ids[#ids + 1] = e.id end
    local c = cdb()
    c.seen = B.Seen(type(c.seen) == "table" and c.seen or {}, ids, num(pc(_G.time)) or 0)
    for id, x in pairs(extra) do x.since = c.seen[id] end
    return entries, extra, free, total
end

---------------------------------------------------------------- F171: consumable supply forecast
-- How long the carried consumables last, from this character's own use: every bag-count decrease is a use (not while a bank, vendor,
-- mailbox, trade or auction window is open: that is a move). Time is the online clock (a gap between two looks counts at most an hour), so a day
-- offline does not thin the rate. Local only (TorporSimCharDB.butler.supply): item ids and counts. The save stays on this machine;
-- John's tool answer (which does go to the server) is only a coarse aggregate (low count and category names), see butler.supply_forecast.
B.SUPPLY_ITEMS, B.SUPPLY_EVENTS, B.SUPPLY_RUNS = 40, 30, 30
B.SUPPLY_WINDOW, B.SUPPLY_MIN, B.SUPPLY_GAP, B.SUPPLY_LOW_H, B.SUPPLY_LOW_N = 24 * 3600, 900, 3600, 2, 5
local SUPPLY_NAMES = { food = "Food", water = "Water", potion = "Potions", flask = "Flasks", bandage = "Bandages", reagent = "Reagents", ammo = "Ammo" }
B.SUPPLY_NAMES = SUPPLY_NAMES
-- (item class, subclass, name) -> food | water | potion | flask | bandage | reagent | ammo | nil. Class 0 consumable (1 potion, 2 elixir,
-- 3 flask, 5 food and drink, 7 bandage), 5 reagent, 6 projectile (ammo)
function B.SupplyCategory(cls, sub, name)
    cls, sub = num(cls), num(sub)
    if cls == 5 then return "reagent" elseif cls == 6 then return "ammo" end
    if cls ~= 0 then return nil end
    if sub == 5 then
        local n = low(name)
        return (n:find("water", 1, true) or n:find("drink", 1, true) or n:find("juice", 1, true) or n:find("tea", 1, true)) and "water" or "food"
    end
    if sub == 1 or sub == 2 then return "potion" elseif sub == 3 then return "flask" elseif sub == 7 then return "bandage" end
end
local function supplyEvents(it, clock)
    local ev, keep = it.ev, {}
    for _, e in ipairs(ev) do if clock - e.c <= B.SUPPLY_WINDOW then keep[#keep + 1] = e end end
    while #keep > B.SUPPLY_EVENTS do table.remove(keep, 1) end
    it.ev = keep
    return keep
end
-- st: the saved state {clock, last, items = {[id] = {n, t, ev = {{c, k, r}}}}, cat = {[id] = cat}, runs = {clock...}}
-- counts {[id] = n} of the supplies in the bags now; cats {[id] = cat}; skip: a move, not a use; inRun: in an instance
function B.SupplyTick(st, nowT, counts, cats, skip, inRun)
    st.items, st.cat, st.runs, st.clock = st.items or {}, st.cat or {}, st.runs or {}, st.clock or 0
    nowT = num(nowT) or 0
    if st.last then st.clock = st.clock + max(0, min(nowT - st.last, B.SUPPLY_GAP)) end
    st.last = nowT
    local ids = {}
    for id in pairs(counts or {}) do ids[id] = true end
    for id in pairs(st.items) do ids[id] = true end
    for id in pairs(ids) do
        local cur = (counts or {})[id] or 0
        local it = st.items[id]
        if not it then
            it = { n = cur, t = st.clock, ev = {} }
            st.items[id] = it
            st.cat[id] = st.cat[id] or (cats and cats[id])
        elseif cur ~= it.n then
            if cur < it.n and not skip then it.ev[#it.ev + 1] = { c = st.clock, k = it.n - cur, r = inRun or nil } end
            it.n, it.t = cur, st.clock
        end
        supplyEvents(it, st.clock)
    end
    local count = 0
    for _ in pairs(st.items) do count = count + 1 end
    while count > B.SUPPLY_ITEMS do -- the longest untouched one goes first (an empty one before a stocked one)
        local worst, wt
        for id, it in pairs(st.items) do
            local t = it.t + (it.n > 0 and 1e9 or 0)
            if not wt or t < wt then worst, wt = id, t end
        end
        st.items[worst], st.cat[worst], count = nil, nil, count - 1
    end
    return st
end
-- nowT (wall time): a reload or a re-entry within 10 minutes of the last stamp is the same run
function B.SupplyNoteRun(st, nowT)
    st.runs, st.clock = st.runs or {}, st.clock or 0
    nowT = num(nowT) or num(pc(_G.time)) or 0
    if st.runT and nowT - st.runT < 600 and nowT >= st.runT then return end
    st.runT = nowT
    st.runs[#st.runs + 1] = st.clock
    while #st.runs > B.SUPPLY_RUNS do table.remove(st.runs, 1) end
end
-- one item -> {id, cat, have, perHour, hours, runs, low}; hours / runs are nil until a use was seen (and 15 minutes watched)
function B.SupplyForecast(st, id)
    local it = st and st.items and st.items[id]
    if not it then return nil end
    local clock = st.clock or 0
    local used, inRun = 0, 0
    for _, e in ipairs(it.ev) do
        if clock - e.c <= B.SUPPLY_WINDOW then used = used + e.k; if e.r then inRun = inRun + e.k end end
    end
    local watched = min(clock, B.SUPPLY_WINDOW)
    local f = { id = id, cat = st.cat and st.cat[id], have = it.n }
    if watched >= B.SUPPLY_MIN and used > 0 then
        f.perHour = used / (watched / 3600)
        f.hours = it.n / f.perHour
    elseif it.n == 0 and used > 0 then
        f.hours = 0
    end
    local runs = 0
    for _, c in ipairs(st.runs or {}) do if clock - c <= B.SUPPLY_WINDOW then runs = runs + 1 end end
    if runs > 0 and inRun > 0 then f.runs = floor(it.n / (inRun / runs)) end
    if f.hours then f.low = f.hours < B.SUPPLY_LOW_H else f.low = it.n <= B.SUPPLY_LOW_N end -- no rate yet: few in the bags is low
    return f
end
-- every tracked item with a use seen or few left: low first, then the fewest hours
function B.SupplyList(st)
    local out = {}
    for id, it in pairs((st and st.items) or {}) do
        local f = B.SupplyForecast(st, id)
        if f and (f.hours or f.low) then out[#out + 1] = f end
    end
    table.sort(out, function(a, b)
        if a.low ~= b.low then return a.low end
        local ah, bh = a.hours or 1e9, b.hours or 1e9
        if ah ~= bh then return ah < bh end
        return a.id < b.id
    end)
    return out
end
function B.SupplyText(f)
    if not f then return "" end
    if not f.hours then return string.format(L["%.0f left, usage not seen yet"], f.have or 0) end
    local h = f.hours
    local t = h < 59.5 / 60 and string.format(L["~%.0f min left"], h * 60) or (h >= 10 and string.format(L["~%.0f hours"], h) or string.format(L["~%.1f hours"], h))
    if h < 59.5 / 60 then return t end
    return t .. (f.runs and (" / " .. string.format(L["%.0f runs left"], f.runs)) or (" " .. L["left"]))
end
function B.SupplyState()
    local c = cdb()
    if type(c.supply) ~= "table" then c.supply = {} end
    return c.supply
end
-- a bank, vendor, mailbox, trade or auction window open: a count that falls is a move
function B.SupplySkip()
    local X = ns.Transfer
    if X and (X.atBank or X.atMail) then return true end
    for _, n in ipairs({ "MerchantFrame", "BankFrame", "MailFrame", "TradeFrame", "AuctionHouseFrame", "AuctionFrame" }) do
        local fr = _G[n]
        if fr and pc(fr.IsShown, fr) then return true end
    end
    return false
end
local supplyNo = {} -- ids known not to be supplies (this session)
-- read the bags now (reagent bag 5 included, through ns.BagIDs) and tick the forecast
function B.SupplyRead()
    local st, CC, counts = B.SupplyState(), _G.C_Container, {}
    st.cat = st.cat or {}
    -- a read that failed (no API, no slots, item data still loading) is skipped: a fake empty bag must not look like a use
    if not (CC and type(CC.GetContainerItemInfo) == "function") then return nil end
    local slotsRead, partial = 0, false
    for _, b in ipairs(ns.BagIDs()) do
        local n = num(pc(CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0
        slotsRead = slotsRead + n
        for s = 1, n do
            local d = pc(CC.GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id and not supplyNo[id] then
                local cat = st.cat[id]
                if not cat then
                    local name, _, _, _, _, _, _, _, _, _, _, cls, sub = info(id)
                    if name then
                        cat = B.SupplyCategory(cls, sub, name)
                        if cat then st.cat[id] = cat else supplyNo[id] = true end
                    else partial = true end
                end
                if cat then counts[id] = (counts[id] or 0) + (num(d.stackCount) or 1) end
            end
        end
    end
    if slotsRead == 0 or partial then return nil end
    local inst = pc(_G.IsInInstance)
    return B.SupplyTick(st, num(pc(_G.time)) or 0, counts, st.cat, B.SupplySkip(), inst and true or false)
end
-- one low-supply or forecast row per item for the to-do jobs (at most n)
function B.SupplyJobs(n)
    local jobs = {}
    for _, f in ipairs(B.SupplyList(B.SupplyState())) do
        if #jobs >= (n or 4) then break end
        local fx = B.FactsOf(f.id, nil)
        local nm = fx.name or ("item:" .. f.id)
        jobs[#jobs + 1] = { text = (f.low and (L["Low supply"] .. ": ") or "") .. nm .. " (" .. L[SUPPLY_NAMES[f.cat or ""] or "Supplies"] .. ")",
            sub = B.SupplyText(f), icon = fx.icon, val = tostring(f.have) .. "x" }
    end
    return jobs
end

-- sell one stack of id to the open merchant (a right-click: a hardware event)
function B.SellToVendor(id)
    local CC = _G.C_Container
    for _, b in ipairs(ns.BagIDs()) do
        for sl = 1, num(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0 do
            local d = pc(CC and CC.GetContainerItemInfo, b, sl)
            if type(d) == "table" and num(d.itemID) == id and not d.isLocked then
                local S = ns.Sell
                if S and S.Own then S.Own(pc, CC and CC.UseContainerItem or _G.UseContainerItem, b, sl) -- John's own sale: not a choice to learn from
                else pc(CC and CC.UseContainerItem or _G.UseContainerItem, b, sl) end
                return true
            end
        end
    end
    return false
end

-- the class trainer last visited (TRAINER_SHOW / TRAINER_UPDATE at a class trainer): {at, npc, zone, sub, x, y, services}
function B.ScanTrainer()
    if pc(_G.IsTradeskillTrainer) then return end
    local Lg = ns.Log
    local svc = Lg and Lg.TrainerServices and (Lg.TrainerServices()) or {} -- F042: the one scan (service kind found by value)
    local W = ns.Way
    local x, y; if W and W.PlayerPos then x, y = select(2, W.PlayerPos()) end -- not "W and f()": that keeps only the map
    cdb().trainer = { at = num(pc(_G.time)) or 0, npc = pc(_G.UnitName, "npc"), zone = pc(_G.GetRealZoneText), sub = pc(_G.GetSubZoneText), x = x, y = y, services = svc }
end
function B.Trainer() local t = cdb().trainer; return type(t) == "table" and t or nil end

-- the goals for this character, in order: class spells, profession training, riding
local HOME = { Human = "Stormwind", Dwarf = "Ironforge", Gnome = "Gnomeregan", NightElf = "Darnassus", Orc = "Orgrimmar", Troll = "Darkspear Trolls",
    Tauren = "Thunder Bluff", Scourge = "Undercity", Undead = "Undercity" }
local function honored()
    local _, race = pc(_G.UnitRace, "player")
    local home = HOME[race or ""]
    for _, f in ipairs(home and ns.Rep and pc(ns.Rep.All) or {}) do if f.name and f.name:find(home, 1, true) then return (num(f.st) or 0) >= 6 end end
    return false
end
local function spellKnown(id) return pc(_G.IsPlayerSpell, id) or pc(_G.IsSpellKnown, id) or false end
function B.ReadGoals()
    local goals, lv = {}, level()
    local tr = B.Trainer()
    local sg = tr and B.SpellGoal(tr.services, lv)
    if sg then goals[#goals + 1] = sg end
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    if data then
        local known, skills = pc(CB.Known)
        local names = {}
        for p in pairs(skills or {}) do if data.profs[p] then names[#names + 1] = p end end
        table.sort(names)
        for _, p in ipairs(names) do local g = B.ProfGoal(p, data.profs[p], skills[p], (known or {})[p], lv); if g then goals[#goals + 1] = g end end
    end
    local kn = {}
    for _, r in ipairs(B.RIDING) do kn[r.spell] = spellKnown(r.spell) end
    if kn[33391] then kn[33388] = true end
    local rg = B.RidingGoal(lv, kn, honored())
    if rg then goals[#goals + 1] = rg end
    return goals
end

---------------------------------------------------------------- F148 shareable goals
-- Each character keeps a snapshot of its own B.ReadGoals result (chars[k].goalSnap, local only) so the Everyone view can show every
-- character's gold goals against that character's own gold, plus up to B.GOAL_MAX item and kill goals (chars[k].farmGoals). Items are
-- counted in the bags and the bank (Chars data); a kill goal counts the own farm record's kills from the day it was set (Farms.Own).
-- Sharing (consent "goals", off by default): B.ShareBlock goes into the character export for the logged-in character only, as
-- kind / label / percent. No gold amount and no other character ever leaves the addon.
B.GOAL_MAX = 6
B.SNAP_DAYS = 30 -- a gold goal snapshot older than this is not trusted: wiped by an empty read, not shared
local function snapStale(e)
    local sn = type(e) == "table" and e.goalSnap
    return type(sn) == "table" and (num(pc(_G.time)) or 0) - (num(sn.at) or 0) > B.SNAP_DAYS * 86400
end
local function snapKeep(g) return { key = g.key, label = g.label, cost = num(g.cost) or 0, away = num(g.away), detail = g.detail } end
function B.SnapGoals(e, goals)
    if type(e) ~= "table" then return e end
    local list = {}
    for _, g in ipairs(goals or {}) do list[#list + 1] = snapKeep(g) end
    e.goalSnap = { at = num(pc(_G.time)) or 0, list = list }
    return e
end

-- chars (TorporSimDB.chars), me (the logged-in key) -> {{key, name, gold = goals against that character's gold, met, farm}}; you first, then by name
function B.AltGoals(chars, me, own)
    local out = {}
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        local snap = type(e) == "table" and type(e.goalSnap) == "table" and e.goalSnap.list
        if type(snap) == "table" and (#snap > 0 or (type(e.farmGoals) == "table" and #e.farmGoals > 0)) then
            local copy = {}
            for i, g in ipairs(snap) do copy[i] = snapKeep(g) end
            local gold, met = B.Goals(num(e.money) or 0, copy)
            out[#out + 1] = { key = k, name = e.name or tostring(k):match("^[^-]+") or k, gold = gold, met = met, farm = B.FarmProgress(e, own or {}) }
        end
    end
    table.sort(out, function(a, b)
        if (a.key == me) ~= (b.key == me) then return a.key == me end
        return low(a.name) < low(b.name)
    end)
    return out
end

local function haveItem(e, id)
    local n = 0
    for _, where in ipairs({ "bags", "bank" }) do
        for _, x in ipairs(type(e[where]) == "table" and e[where] or {}) do if type(x) == "table" and num(x[1]) == id then n = n + (num(x[2]) or 1) end end
    end
    return n
end
-- spec {kind = "item" | "kill", id (item), name, want}; own = Farms.Own() (the kill goal's base) -> true | nil, why
function B.AddFarmGoal(e, spec, own)
    if type(e) ~= "table" or type(spec) ~= "table" then return nil, "bad goal" end
    local kind, want = spec.kind, floor(num(spec.want) or 0)
    if kind ~= "item" and kind ~= "kill" then return nil, "kind" end
    if want < 1 or want > 100000 then return nil, "want" end
    local name = tostring(spec.name or ""):sub(1, 60)
    local id = num(spec.id)
    if kind == "item" and not id then return nil, "an item goal needs an item id" end
    if kind == "kill" and name == "" then return nil, "a kill goal needs a mob name" end
    e.farmGoals = type(e.farmGoals) == "table" and e.farmGoals or {}
    for _, g in ipairs(e.farmGoals) do
        if g.kind == kind and ((kind == "item" and g.id == id) or (kind == "kill" and low(g.name) == low(name))) then g.want = want; return true end
    end
    if #e.farmGoals >= B.GOAL_MAX then return nil, "max " .. B.GOAL_MAX end
    e.farmGoals[#e.farmGoals + 1] = { kind = kind, id = kind == "item" and id or nil, name = name ~= "" and name or ("item:" .. id), want = want,
        have = kind == "kill" and 0 or nil }
    return true
end
function B.RemoveFarmGoal(e, i)
    if type(e) == "table" and type(e.farmGoals) == "table" and e.farmGoals[i] then table.remove(e.farmGoals, i); return true end
end
-- the best drop rate of an item in the own loot record -> mob, items per kill | nil
local function dropRate(own, id)
    local bm, br
    for mob, r in pairs(type(own) == "table" and own or {}) do
        local k, n = num(r.k) or 0, type(r.i) == "table" and num(r.i[id]) or 0
        if k > 0 and n > 0 and (not br or n / k > br) then bm, br = mob, n / k end
    end
    return bm, br
end
-- F396 arrivals: items that come from a mailbox, bank, vendor, auction house, trade or a craft are not farmed. While one of those windows is
-- open, and for ARRIVAL_SECS after it closes, a rise in an item goal's count is credited to g.ign and never counts toward the goal.
B.ARRIVAL_SECS = 3
B.win = { open = {}, closedAt = nil }
function B.NoteWindow(kind, open, t)
    B.win.open[kind] = open and true or nil
    if not open then B.win.closedAt = num(t) or 0 end
end
function B.InArrival(t)
    if next(B.win.open) then return true end
    return B.win.closedAt ~= nil and (num(t) or 0) - B.win.closedAt <= B.ARRIVAL_SECS
end
local function itemCount(id)
    local C = _G.C_Item
    local n = ns.Compat and ns.Compat.ItemCount and pc(ns.Compat.ItemCount, id, true) -- bags + bank (the client keeps the bank count)
    if num(n) == nil and C and C.GetItemCount then n = pc(C.GetItemCount, id, true) end
    if num(n) == nil and _G.GetItemCount then n = pc(_G.GetItemCount, id, true) end
    return num(n)
end
-- bags settled (BAG_UPDATE_DELAYED): credit this character's item goals with what rose while an arrival window was open
function B.GoalSettle(e, t)
    if type(e) ~= "table" or type(e.farmGoals) ~= "table" then return end
    local arriving = B.InArrival(t)
    for _, g in ipairs(e.farmGoals) do
        if g.kind == "item" then
            local c = itemCount(g.id)
            if c then
                if g.last and arriving and c > g.last then g.ign = (num(g.ign) or 0) + (c - g.last) end
                g.ign = min(num(g.ign) or 0, c)
                if g.ign == 0 then g.ign = nil end
                g.last = c
            end
        end
    end
end
function B.EtaText(eta)
    local s = eta and num(eta.secs)
    if not s then return nil end
    if s < 3600 then return string.format(L["about %.0f min"], max(1, math.ceil(s / 60))) end
    return string.format(L["about %.1f h"], s / 3600)
end
-- the place that a goal points to: an item -> the best WhereFor row (one you are not too low for first); a kill -> that mob's row
local function goalWhere(g, o)
    local c, w = o.cache, o.where
    local ck = c and (g.kind .. "|" .. tostring(g.id or low(g.name)) .. "|" .. tostring(w and w.zone) .. "|" .. tostring(w and w.continent) .. "|" .. tostring(w and w.level))
    if ck and c[ck] ~= nil then return c[ck] or nil end
    local F = ns.Farms
    local data = o.data or (F and F.Data and pc(F.Data))
    local r = B.GoalWhere(g, o)
    if ck and type(data) == "table" then -- never keep a miss while the data is missing (not loaded, in combat)
        if (c.n or 0) >= 40 then for k in pairs(c) do c[k] = nil end end
        c.n = (c.n or 0) + 1
        c[ck] = r or false
    end
    return r
end
function B.GoalWhere(g, o)
    local F = ns.Farms
    local data = o.data or (F and F.Data and pc(F.Data))
    if not (F and type(data) == "table") then return nil end
    if g.kind == "item" and g.id then
        local list = F.GoalPlaces and F.GoalPlaces(data, g.id, o.where) or {}
        local best = list[1]
        for _, w in ipairs(list) do if not w.over then best = w; break end end
        return best and { mob = best.row[2], zone = best.row[3], row = best.row, score = best.score, own = best.own } or nil
    end
    local q = low(g.name)
    for _, r in ipairs(type(data.rows) == "table" and data.rows or {}) do
        if low(r[2]) == q then return { mob = r[2], zone = r[3], row = r } end
    end
end
-- -> {{kind, label, id, have, want, pct, ready, eta = {kills, mob, secs?, pace?} | nil, where = {mob, zone, row} | nil}}; kill counts are the
-- character's own (B.CountKills). o (B.GoalOpts, this character only): live = count with C_Item (bags + bank) minus the arrivals;
-- run = {secs, items} the farm run; kph = kills an hour (number or function(mob)); where = WhereFor's player table
function B.FarmProgress(e, own, o)
    local out = {}
    o = o or {}
    for _, g in ipairs(type(e) == "table" and type(e.farmGoals) == "table" and e.farmGoals or {}) do
        local want, have, eta = num(g.want) or 1, 0, nil
        if g.kind == "item" then
            local c = o.live and itemCount(g.id)
            if c then
                if g.last and B.InArrival(o.now or num(pc(_G.GetTime)) or 0) and c > g.last then c = g.last end -- not settled yet
                have = max(0, c - (num(g.ign) or 0))
            else have = haveItem(e, g.id) end
            if have < want then
                local left = want - have
                local run = o.run
                local gained = type(run) == "table" and type(run.items) == "table" and num(run.items[g.id]) or 0
                if type(run) == "table" and (num(run.secs) or 0) >= 300 and gained > 0 then
                    eta = { secs = left / (gained / run.secs * 3600) * 3600, pace = "run" }
                end
                local mob, rate = dropRate(own, g.id)
                if mob then
                    eta = eta or {}
                    eta.kills, eta.mob = math.ceil(left / rate), mob
                    local kph = type(o.kph) == "function" and num(pc(o.kph, mob)) or num(o.kph)
                    if not eta.secs and kph and kph > 0 then eta.secs, eta.pace = eta.kills / kph * 3600, "rate" end
                end
            end
        else
            have = num(g.have) or 0 -- this character's own count (B.CountKills); the account-wide farm record mixes in the alts' kills
        end
        local w = not o.noWhere and (not (have >= want) or g.kind == "kill") and (o.where or o.data) and goalWhere(g, o) or nil
        out[#out + 1] = { kind = g.kind, label = g.name, id = g.id, have = have, want = want, pct = floor(min(1, have / want) * 100 + 0.5), ready = have >= want, eta = eta, where = w }
    end
    return out
end
-- the live opts for this character's goals (the logged-in one: the client counts and the run are its own)
-- noWhere: the caller shows no places (the share block, the tool lists): no WhereFor run; the places of the panel are cached (B.whereCache)
function B.GoalOpts(noWhere)
    local F, W, S = ns.Farms, ns.Way, ns.Session
    B.whereCache = B.whereCache or {}
    local o = { live = true, now = num(pc(_G.GetTime)) or 0, noWhere = noWhere or nil, cache = B.whereCache }
    local own = F and F.Own and pc(F.Own) or {}
    o.where = { zone = pc(_G.GetRealZoneText), level = level(), own = own, continent = W and W.PlayerContinent and pc(W.PlayerContinent) or nil }
    local r = S and S.FarmStats and F and select(2, pc(S.FarmStats, F)) or nil
    if type(r) == "table" and r.secs and r.items then o.run = { secs = r.secs, items = r.items } end
    o.kph = function(mob)
        local rec = own[mob]
        local kt = rec and F and F.KillTimeOf and F.KillTimeOf(rec)
        if kt then return 3600 / (kt + (F.TRAVEL or 8)) end
        return F and F.KillsPerHour and F.KillsPerHour(0) or nil
    end
    return o, own
end
-- the Way pin to a goal's best place (a plan step at its first spot); -> steps
function B.PinGoal(p)
    local w = type(p) == "table" and p.where
    local F = ns.Farms
    if not (w and w.row and F and F.Plan) then return 0 end
    return F.Plan(w.row)
end

function B.GoalIcon(g)
    return g.key == "riding" and "Interface\\Icons\\Ability_Mount_RidingHorse" or g.key == "spells" and "Interface\\Icons\\INV_Misc_Book_11" or "Interface\\Icons\\INV_Misc_Note_01"
end
-- one item / kill goal as a list row: name, have / want, a bar, the ETA when the own loot record has a rate
function B.FarmRow(p)
    local sub = string.format("%.0f / %.0f", p.have, p.want)
    if p.eta then
        if p.eta.kills and p.eta.mob then sub = sub .. " · " .. string.format(L["about %.0f kills at %s"], p.eta.kills, p.eta.mob) end
        local t = B.EtaText(p.eta)
        if t then sub = sub .. " · " .. t end
    end
    if p.where and not p.ready then sub = sub .. " · " .. string.format(L["%s, %s"], p.where.mob, p.where.zone) end
    local icon = p.kind == "item" and p.id and (ns.Compat and ns.Compat.ItemIcon and ns.Compat.ItemIcon(p.id) or pc(_G.GetItemIcon, p.id)) or (p.kind == "kill" and "Interface\\Icons\\Ability_Rogue_Eviscerate") or nil
    local row = { text = p.label, sub = sub, goal = { have = p.have, cost = p.want }, val = p.ready and ("|cff4CC26A" .. L["Ready"] .. "|r") or (p.pct .. "%"), icon = icon or "Interface\\Icons\\INV_Misc_Note_01" }
    if p.where and p.where.row and not p.ready then row.btn, row.onBtn = L["Go"], function() B.PinGoal(p) end end
    return row
end

-- this character: refresh its snapshot (and its kill counts) -> the chars entry
-- the goals are read only when due (login, a changed context B.Dirty("ctx"), logout): views and tools call this on every refresh and must not
-- cost a read each time (the open path caches them the same way). An empty read never wipes a saved snapshot (Crafts / trainer data not there yet).
B.snapDue = true
function B.MeKey() return meKey() end
function B.SnapMe(force)
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB
    if not d then return nil end
    d.chars = type(d.chars) == "table" and d.chars or {}
    local k = meKey()
    d.chars[k] = type(d.chars[k]) == "table" and d.chars[k] or {}
    local e = d.chars[k]
    if B.snapDue or force or not e.goalSnap then
        B.snapDue = false
        local c = B.cache
        local goals = c and c.goals or B.ReadGoals()
        local had = type(e.goalSnap) == "table" and type(e.goalSnap.list) == "table" and #e.goalSnap.list > 0
        if #goals > 0 or not had or snapStale(e) then B.SnapGoals(e, goals) end
    end
    return e
end
-- Farms.OnLoot: mobs counted per kill {[mob] = n} -> this character's kill goals for those mobs (only goals that exist are stored)
function B.CountKills(counted, key)
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB
    local e = d and type(d.chars) == "table" and d.chars[key or meKey()]
    if type(e) ~= "table" or type(e.farmGoals) ~= "table" then return end
    local byLow = {}
    for mob, n in pairs(counted) do byLow[low(mob)] = (byLow[low(mob)] or 0) + n end
    for _, g in ipairs(e.farmGoals) do
        local n = g.kind == "kill" and byLow[low(g.name)]
        if n then g.have = (num(g.have) or 0) + n end
    end
end
-- the "N of M met" text of a character's header: nothing when it has no gold goals (only item / kill goals)
function B.GoldHeadCount(met, n) return n > 0 and string.format(L["%d of %d met"], met, n) or "" end
function B.MetText(a) return B.GoldHeadCount(a.met, #a.gold) end

function B.KnownMob(data, mob)
    if type(data) ~= "table" then return true end -- no farm pack loaded: nothing to say
    local q = low(mob)
    for _, r in ipairs(type(data.rows) == "table" and data.rows or {}) do if low(r[2]) == q then return true end end
    return false
end
-- /tsim goal | goal item <id> <n> | goal kill <n> <mob name> | goal pin <i> | goal remove <i> -> the text said
function B.Command(arg)
    local e = B.SnapMe()
    local F = ns.Farms
    local own = F and F.Own and pc(F.Own) or {}
    local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
    arg = tostring(arg or "")
    local a, b = arg:match("^item%s+(%d+)%s+(%d+)$")
    if a then
        local name = pc(_G.GetItemInfo, tonumber(a))
        local ok, why = B.AddFarmGoal(e or {}, { kind = "item", id = tonumber(a), name = name or ("item:" .. a), want = tonumber(b) }, own)
        return say(ok and L["Goal saved"] or tostring(why))
    end
    local n, mob = arg:match("^kill%s+(%d+)%s+(.+)$")
    if n then
        local ok, why = B.AddFarmGoal(e or {}, { kind = "kill", name = mob, want = tonumber(n) }, own)
        if ok and F and F.Data and not B.KnownMob(F.Data(), mob) then return say(L["Goal saved, but that mob is not in the farm pack: kills count only when its name matches a looted mob"]) end
        return say(ok and L["Goal saved"] or tostring(why))
    end
    local pn = arg:match("^pin%s+(%d+)$")
    if pn then
        local o = B.GoalOpts()
        local p = B.FarmProgress(e or {}, own, o)[tonumber(pn)]
        return say(p and B.PinGoal(p) > 0 and L["Goal place pinned"] or L["No place known for that goal"])
    end
    local i = arg:match("^remove%s+(%d+)$")
    if i then return say(B.RemoveFarmGoal(e or {}, tonumber(i)) and L["Goal removed"] or L["No such goal"]) end
    local o = B.GoalOpts()
    for k, p in ipairs(B.FarmProgress(e or {}, own, o)) do
        say(string.format("%d. %s %.0f / %.0f%s%s", k, p.label, p.have, p.want, p.eta and B.EtaText(p.eta) and (" - " .. B.EtaText(p.eta)) or "", p.where and (" - " .. p.where.mob .. ", " .. p.where.zone) or ""))
    end
    say("/tsim goal item <item id> <n>, /tsim goal kill <n> <mob name>, /tsim goal pin <number>, /tsim goal remove <number>")
end

-- Revoking consent "goals": no cached export of any character (TorporSimDB.chars[k].charJson, what TorporSync and /tsim all upload) keeps a
-- goals list: rewritten with {off = T}; one that does not decode is dropped (the next logout writes it again). Mirrors Personal.Scrub.
function B.Scrub()
    if ns.Consent and ns.Consent.Get("goals") then return end
    local m = { off = num(pc(_G.time)) or 0 }
    local d = _G.TorporSimDB
    for _, e in pairs(type(d) == "table" and type(d.chars) == "table" and d.chars or {}) do
        local j = type(e) == "table" and e.charJson
        if type(j) == "string" and j:find('"goals":', 1, true) then
            local ok, t = pcall(function() return ns.JsonDecode(j) end)
            if not (ok and type(t) == "table") then e.charJson = nil
            elseif not (type(t.goals) == "table" and t.goals.list == nil) then t.goals = m; e.charJson = ns.Json.encode(t) end
        end
    end
end
if ns.On then ns.On("CONSENT", B.Scrub) end

-- the export's goals block for the logged-in character: nil (never asked), {off = T} (answered No: the site forgets), {list = {{k, l, pct}}}
-- (k gold | item | kill, label, percent). No gold amounts, no other character.
function B.ShareBlock()
    local C = ns.Consent
    if not (C and C.Answered and C.Answered("goals")) then return nil end
    if not C.Get("goals") then return { off = num(pc(_G.time)) or 0 } end
    local e = B.SnapMe()
    local list = {}
    if type(e) == "table" then
        local copy = {}
        if not snapStale(e) then
            for i, g in ipairs(type(e.goalSnap) == "table" and type(e.goalSnap.list) == "table" and e.goalSnap.list or {}) do copy[i] = snapKeep(g) end
        end
        for _, g in ipairs((B.Goals(num(e.money) or 0, copy))) do
            list[#list + 1] = { k = "gold", l = tostring(g.label or g.key or ""):sub(1, 60), pct = g.cost > 0 and floor(min(1, g.have / g.cost) * 100 + 0.5) or 100 }
        end
        local o, own = B.GoalOpts(true)
        for _, p in ipairs(B.FarmProgress(e, own, o)) do list[#list + 1] = { k = p.kind, l = p.label, pct = p.pct } end
    end
    return { list = list }
end

---------------------------------------------------------------- the open path, cached per auction scan (owner 2026-12-09: opening lagged)
-- Prices, buy advice and flips change only with a scan: computed once per scan (AH.Latest().at) and kept. Item facts are kept until the
-- bags change (BAG_UPDATE_DELAYED) or the item data arrives; the context (quest needs, known reagents) and goals until the quest log or
-- the professions change. Nothing here parses PriceHistory more than once per scan.
B.cache = {}
function B.ScanKey() local A = ns.AH; local st = A and A.Latest and pc(A.Latest); return type(st) == "table" and tostring(st.at or "?") or "none", st end
local function cache()
    local k, st = B.ScanKey()
    if B.cache.key ~= k then B.cache = { key = k, st = st, facts = {}, plain = {}, advice = {} } end
    return B.cache
end
-- what = "bags" (item facts) | "ctx" (context, goals and facts) | "item" (one id)
function B.Dirty(what, id)
    local c = B.cache
    if what == "ctx" then B.snapDue = true; c.goals = nil end
    if not c.key then return end
    if what == "item" and id then c.facts[id], c.plain[id] = nil, nil; return end
    c.facts, c.plain, c.bagExtra = {}, {}, nil
    if what == "ctx" then c.ctx, c.goals = nil, nil end
end
function B.Ctx() local c = cache(); c.ctx = c.ctx or B.Context(); return c.ctx end
-- facts of an item in the bags (with the slot's bound/quest flags) or anywhere else (plain)
function B.FactsOf(id, extra)
    local c = cache()
    local t = extra and c.facts or c.plain
    local f = t[id]
    if not f then f = B.Facts(id, B.Ctx(), extra); t[id] = f end
    return f
end
local function priceOf(id)
    local st = cache().st
    local it = type(st) == "table" and type(st.items) == "table" and st.items[id]
    return type(it) == "table" and num(it.min) or nil
end
local function adviceOf(id, need)
    local c, R = cache(), ns.PriceRule
    if c.advice[id] == nil then c.advice[id] = R and R.BuyAdvice and pc(R.BuyAdvice, id, nil, need) or false end
    return c.advice[id] or nil
end
local function itemName(id)
    local n = select(1, info(id))
    if not n and ns.Panels and ns.Panels.GetItem then n = ns.Panels.GetItem(id) end
    return n or ("item:" .. id)
end
local function goTo(tab) return function() if ns.UI and ns.UI.Open then ns.UI.Open(tab) end end end

---------------------------------------------------------------- F085 (client): Open next, category deposit, the bag tint
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function slotInfo(b, s) local CC = _G.C_Container; local d = pc(CC and CC.GetContainerItemInfo, b, s); return type(d) == "table" and d or nil end
local function shown(fr) return fr and pc(fr.IsShown, fr) and true or false end
-- why a bag item use must not run now (a use sells at a merchant, deposits at the bank, attaches at the mailbox, trades, posts) | nil
function B.UseBlocked()
    if pc(_G.InCombatLockdown) then return L["Not in combat"] end
    local X = ns.Transfer
    if (X and (X.atBank or X.atMail)) or shown(_G.MerchantFrame) or shown(_G.TradeFrame) or (ns.AH and ns.AH.open) then
        return L["Close the merchant, bank, mailbox or trade window first."]
    end
end
-- F393: the stacks in my bags John puts in the disenchant bucket, live -> {{id, bag, slot, locked}} (bags in order; none in combat)
function B.DisenchantBucket()
    local out = {}
    if pc(_G.InCombatLockdown) then return out end
    local _, extra = B.ReadBags()
    B.WithChain(function()
        for _, b in ipairs(ns.BagIDs()) do
            for sl = 1, num(pc(_G.C_Container and _G.C_Container.GetContainerNumSlots, b)) or 0 do
                local d = slotInfo(b, sl)
                local id = d and num(d.itemID)
                if id and B.Section(B.FactsOf(id, extra[id])) == "disenchant" then out[#out + 1] = { id = id, bag = b, slot = sl, locked = d.isLocked and true or nil } end
            end
        end
    end)
    return out
end
-- "Disenchant next": prepare only. The Disenchant page shows the next stack with its secure button; casting is the player's click.
function B.PrepareDisenchant()
    local D = ns.Disenchant
    if not (D and D.PrepareNext) then return nil end
    local why = B.UseBlocked()
    if why then say(why); return nil end
    return D.PrepareNext(B.DisenchantBucket())
end
-- openable stacks in the bags, live: {{bag, slot, id}} (never a lockbox, never a slot the server holds)
function B.Openables()
    local out = {}
    for _, b in ipairs(ns.BagIDs()) do
        local CC = _G.C_Container
        for sl = 1, num(pc(CC and CC.GetContainerNumSlots, b)) or 0 do
            local d = slotInfo(b, sl)
            local id = d and num(d.itemID)
            if id and d.hasLoot and not d.isLocked and not lockbox(id) then out[#out + 1] = { bag = b, slot = sl, id = id } end
        end
    end
    return out
end
-- one open per click (the click is the hardware event)
function B.OpenNext()
    local why = B.UseBlocked()
    if why then say(why); return false end
    local o = B.Openables()[1]
    if not o then return false end
    local CC = _G.C_Container
    pc(CC and CC.UseContainerItem or _G.UseContainerItem, o.bag, o.slot)
    return true
end

-- F182: the downtime opener. Opt-in (Settings autoOpen, off). One item per step, only in Governor downtime, never in combat or an
-- encounter, never a lockbox or a locked slot, never when the loot might not fit. Event driven: a bag change schedules the next step.
-- If the client refuses the use (a protected call), the opener stops for the session and the F085 Open next button stays.
B.AUTO_DELAY = 0.6
local function freePlain()
    local CC, free = _G.C_Container, 0
    for _, b in ipairs(ns.BagIDs()) do
        local f, fam = pc(CC and CC.GetContainerNumFreeSlots, b)
        if num(fam) == 0 or fam == nil then free = free + (num(f) or 0) end
    end
    return free
end
local function autoOn() local S = ns.Settings; return S and S.Get and S.Get("autoOpen") == true end
-- -> true when one item was used | false, why ("off", "blocked", "busy", "full", "none")
function B.AutoOpenStep()
    if not autoOn() then return false, "off" end
    if B.autoBlocked then return false, "blocked" end
    local G = ns.Governor
    if not (G and G.Downtime and G.Downtime()) or (G.Encounter and G.Encounter()) or B.UseBlocked() then return false, "busy" end
    if freePlain() < 1 then return false, "full" end
    local o = B.Openables()[1]
    if not o then return false, "none" end
    local CC = _G.C_Container
    local f = CC and CC.UseContainerItem or _G.UseContainerItem
    if type(f) ~= "function" then B.autoBlocked = true; return false, "blocked" end
    -- a refused protected call is no Lua error: the same untouched stack twice in a row means the client wants a click
    local d = slotInfo(o.bag, o.slot)
    local sig = o.bag .. ":" .. o.slot .. ":" .. o.id .. ":" .. tostring(d and num(d.stackCount))
    if B.autoSig == sig then B.autoStrikes = (B.autoStrikes or 0) + 1 else B.autoStrikes = 0 end
    if B.autoStrikes >= 2 then
        B.autoBlocked = true; B.autoSig = nil
        say(L["The opener stopped: the game wants a click for this. Use Open next."])
        return false, "blocked"
    end
    B.autoSig = sig
    if not pcall(f, o.bag, o.slot) then
        B.autoBlocked = true
        say(L["The opener stopped: the game wants a click for this. Use Open next."])
        return false, "blocked"
    end
    return true
end
-- a bag change: one step a moment later, never more than one pending
function B.OnBagEvent()
    if B.autoPending or not autoOn() or B.autoBlocked then return end
    local T = _G.C_Timer
    if not (T and T.After) then return end
    B.autoPending = true
    T.After(B.AUTO_DELAY, function()
        B.autoPending = false
        local g = ns.Guard
        if g then g("Butler.AutoOpen", B.AutoOpenStep)() else pcall(B.AutoOpenStep) end
    end)
end

-- the one mover (spec naowh-loot-and-bags 4.7, bank-transfer 4.1): the first move from the click, then one per bag event; each step
-- re-reads the slot; the bank closing, combat or 10 s without progress ends it; a stack still there after its move = the bank is full
B.WATCHDOG = 10
function B.StopMove(msg) B.move = nil; if msg then say(msg) end; if B.page and pc(B.page.IsVisible, B.page) then B.page:Refresh() end end
local function bankOpen() local X = ns.Transfer; return X and X.atBank and not pc(_G.InCombatLockdown) end
local function use(b, s) local CC = _G.C_Container; pc(CC and CC.UseContainerItem or _G.UseContainerItem, b, s) end
function B.Step()
    local m = B.move
    if not m then return false end
    if not bankOpen() then B.StopMove(L["Deposit stopped: the bank closed or combat started."]); return false end
    local last = m.plan[m.i]
    if last then
        local d = slotInfo(last.bag, last.slot)
        if d and d.isLocked then return true end -- the server holds it: the next event
        if d and num(d.itemID) == last.id then
            B.StopMove(string.format(L["The bank is full: %s and %d more stay in your bags."], itemName(last.id), #m.plan - m.i))
            return false
        end
        m.moved = m.moved + 1
    end
    m.i = m.i + 1
    local nx = m.plan[m.i]
    while nx do
        local d = slotInfo(nx.bag, nx.slot)
        if d and num(d.itemID) == nx.id and not d.isLocked then break end
        m.i = m.i + 1; nx = m.plan[m.i]
    end
    if not nx then B.StopMove(string.format(plural(m.moved, "Put %d stack in the bank.", "Put %d stacks in the bank."), m.moved)); return false end
    m.t = num(pc(_G.time)) or 0
    use(nx.bag, nx.slot)
    local T = _G.C_Timer
    if T and T.After then
        local at = m.t
        T.After(B.WATCHDOG + 0.5, function() if B.move == m and m.t == at then B.StopMove(L["Deposit stopped: no answer from the server."]) end end)
    end
    return true
end
-- key: a B.DEPOSIT group; keepOne (Ctrl): the biggest stack of each item stays -> true when a move started
function B.Deposit(key, keepOne)
    if B.move then say(L["Still putting things in the bank: wait for it to finish."]); return false end
    if not bankOpen() then say(L["Open your bank first."]); return false end
    if not B.DEPOSIT[key] then return false end
    local _, extra = B.ReadBags()
    local stacks = {}
    for _, b in ipairs(ns.BagIDs()) do
        local CC = _G.C_Container
        for sl = 1, num(pc(CC and CC.GetContainerNumSlots, b)) or 0 do
            local d = slotInfo(b, sl)
            local id = d and num(d.itemID)
            if id and not d.isLocked then stacks[#stacks + 1] = { bag = b, slot = sl, id = id, count = num(d.stackCount) or 1 } end
        end
    end
    local plan = B.DepositPlan(stacks, function(id) return B.Section(B.FactsOf(id, extra[id] or {})) end, key, keepOne)
    if #plan == 0 then say(L["Nothing of that group to put in the bank."]); return false end
    B.move = { key = key, plan = plan, i = 0, moved = 0 }
    return B.Step()
end
-- "3 of 8" on the group's header while it moves
function B.MoveText(key) local m = B.move; if m and m.key == key then return string.format(L["%d of %d"], m.moved, #m.plan) end end
function B.OnMoveEvent(e)
    if not B.move then return end
    if e == "BANKFRAME_CLOSED" or e == "PLAYER_REGEN_DISABLED" then B.StopMove(L["Deposit stopped: the bank closed or combat started."]) else B.Step() end
end

-- the disposition tint on the game's bag buttons (hooksecurefunc ContainerFrame_Update; TorporSimDB.ui.bagTint = false turns it off)
local tints = setmetatable({}, { __mode = "k" })
local function tintOn() local d = _G.TorporSimDB; return not (type(d) == "table" and type(d.ui) == "table" and d.ui.bagTint == false) end
function B.TintButton(btn, c)
    local t = tints[btn]
    if not c then if t then t:Hide() end return end
    if not t then t = btn:CreateTexture(nil, "ARTWORK", nil, 7); t:SetAllPoints(btn); tints[btn] = t end -- over the icon, under the count
    t:SetColorTexture(c[1], c[2], c[3], c[4]); t:Show()
end
-- the tint for an item carried in the bags (nil: none, or the tint is off); TintBags and the F323 bag window share it
function B.TintOf(id)
    id = num(id)
    if not (id and tintOn()) then return nil end
    local c = cache()
    c.bagExtra = c.bagExtra or select(2, B.ReadBags())
    return B.TintFor(B.FactsOf(id, c.bagExtra[id] or {}))
end
function B.TintBags(frame)
    if not frame then return end
    local name, bag = pc(frame.GetName, frame), pc(frame.GetID, frame)
    for i = 1, num(frame.size) or 0 do
        local btn = name and _G[name .. "Item" .. i]
        if btn then
            local d = tintOn() and slotInfo(bag, pc(btn.GetID, btn))
            B.TintButton(btn, d and B.TintOf(d.itemID) or nil)
        end
    end
end

-- John's tools (F300): the bag state (read); Open next and To bank only as a button the player clicks (prepare)
function B.RegisterTools()
    local TL = ns.Tools
    if B.toolsDone or not (TL and TL.Register) then return false end
    B.toolsDone = true
    TL.Register("butler.bag_status", { kind = "read", desc = "This character's bags: free and total plain slots, low/full, stacks to open, items gathering dust (14+ days, nothing to do)",
        returns = "{ free, total, space = 'low' | 'full' | nil, open, dust }",
        run = function()
            local entries, extra, free, total = B.ReadBags()
            local open, dust, seen = 0, 0, {}
            for _, e in ipairs(entries) do
                if not seen[e.id] then
                    seen[e.id] = true
                    if extra[e.id].open then open = open + 1 end
                    if B.Section(B.FactsOf(e.id, extra[e.id])) == "dust" then dust = dust + 1 end
                end
            end
            return { free = free, total = total, space = B.SpaceLevel(free, total), open = open, dust = dust }
        end })
    -- F148: the logged-in character's goals only (never gold amounts or alts: John's results reach the server). A percent of a gold goal is
    -- cumulative (it follows the purse), so it and the counts are given only under consent "goals"; without it: ready / not ready only
    TL.Register("butler.goals", { kind = "read", desc = "This character's goals: gold goals (name, ready; percent too when goal sharing is on) and item / kill goals (name; have, want, percent when goal sharing is on)",
        returns = "{ gold = { { l, ready, pct? } }, farm = { { k, l, have?, want?, pct? } } }",
        run = function()
            local shared = ns.Consent and ns.Consent.Get and ns.Consent.Get("goals") or false
            local e = B.SnapMe() or {}
            local copy, gold = {}, {}
            for i, g in ipairs(type(e.goalSnap) == "table" and e.goalSnap.list or {}) do copy[i] = snapKeep(g) end
            for _, g in ipairs((B.Goals(num(e.money) or num(pc(_G.GetMoney)) or 0, copy))) do
                gold[#gold + 1] = { l = tostring(g.label or g.key):sub(1, 40), ready = g.ready,
                    pct = shared and (g.cost > 0 and floor(min(1, g.have / g.cost) * 100 + 0.5) or 100) or nil }
            end
            local farm = {}
            local o, own = B.GoalOpts(true)
            for _, p in ipairs(B.FarmProgress(e, own, o)) do farm[#farm + 1] = { k = p.kind, l = p.label:sub(1, 30), have = shared and p.have or nil, want = shared and p.want or nil, pct = shared and p.pct or nil } end
            return { gold = gold, farm = farm }
        end })
    TL.Register("butler.goal_add", { kind = "action", desc = "Add an item goal (item id, name, how many) or a kill goal (mob name, how many) to this character; max 6; the same goal again changes its amount",
        args = { kind = { type = "enum", values = { "item", "kill" }, req = true }, id = { type = "id" }, name = { type = "string", max = 60 },
            want = { type = "number", req = true, min = 1, max = 100000 } },
        returns = "{ goals }",
        run = function(a)
            local e = B.SnapMe()
            if not e then error("no character data", 0) end
            local F = ns.Farms
            local ok, why = B.AddFarmGoal(e, a, F and F.Own and pc(F.Own) or {})
            if not ok then error(why, 0) end
            return { goals = #e.farmGoals }
        end })
    TL.Register("butler.supply_forecast", { kind = "read", desc = "How long this character's consumables last (food, water, potions, flasks, bandages, reagents, ammo) at the observed use: only how many are low and which categories",
        returns = "{ low = how many supplies are low, cats = { category names that have a low supply } } (no items, counts or hours: this answer goes to the server)",
        run = function()
            local low, cats, seen = 0, {}, {}
            for _, f in ipairs(B.SupplyList(B.SupplyState())) do
                if f.low then
                    low = low + 1
                    if f.cat and not seen[f.cat] then seen[f.cat] = true; cats[#cats + 1] = f.cat end
                end
            end
            table.sort(cats)
            return { low = low, cats = cats }
    -- F396: where to get each item / kill goal (public pack data: mob, zone, score), the Way pin, and removing one. Counts only under consent "goals"
        end })
    local function goalAt(n)
        local e = B.SnapMe() or {}
        local o, own = B.GoalOpts()
        local p = B.FarmProgress(e, own, o)[floor(num(n) or 1)]
        if not p then error("no such goal", 0) end
        return p, e, o
    end
    TL.Register("butler.goal_where", { kind = "read", desc = "Where to get each item / kill goal: best places (mob, zone, score) by distance, level fit, rate and your own history, and the ETA at your pace",
        args = { n = { type = "number", min = 1, max = 6 } }, returns = "{ goals = { { k, l, where = { { mob, zone, score } }, etaMins?, have?, want? } } }",
        run = function(a)
            local shared = ns.Consent and ns.Consent.Get and ns.Consent.Get("goals") or false
            local e = B.SnapMe() or {}
            local o, own = B.GoalOpts(true) -- the places are built below
            local F, out = ns.Farms, {}
            local data = F and F.Data and pc(F.Data)
            for i, p in ipairs(B.FarmProgress(e, own, o)) do
                if not a.n or floor(num(a.n) or 0) == i then
                    local places = {}
                    if p.kind == "item" and F and data then
                        for _, w in ipairs(F.GoalPlaces(data, p.id, o.where)) do
                            if #places >= 3 then break end
                            places[#places + 1] = { mob = tostring(w.row[2]):sub(1, 40), zone = w.row[3], score = floor(w.score * 1000 + 0.5) / 1000 }
                        end
                    elseif data then
                        local w = B.GoalWhere({ kind = p.kind, name = p.label }, { data = data })
                        if w then places[1] = { mob = w.mob, zone = w.zone } end
                    end
                    out[#out + 1] = { k = p.kind, l = p.label:sub(1, 30), where = places, etaMins = p.eta and p.eta.secs and math.ceil(p.eta.secs / 60) or nil,
                        have = shared and p.have or nil, want = shared and p.want or nil }
                end
            end
            return { goals = out }
        end })
    TL.Register("butler.goal_pin", { kind = "action", desc = "Pin the best place for goal number n on the map route (one step; no protected action)",
        args = { n = { type = "number", req = true, min = 1, max = 6 } }, returns = "{ steps }",
        run = function(a)
            local p = goalAt(a.n)
            local n = B.PinGoal(p)
            if n == 0 then error("no place known for that goal", 0) end
            return { steps = n }
        end })
    TL.Register("butler.goal_remove", { kind = "action", desc = "Remove goal number n of this character", args = { n = { type = "number", req = true, min = 1, max = 6 } }, returns = "true",
        run = function(a)
            local e = B.SnapMe() or {}
            if not B.RemoveFarmGoal(e, floor(a.n)) then error("no such goal", 0) end
            return true
        end })
    TL.Register("butler.prepare_open", { kind = "prepare", desc = "A button that opens the next clam, crate or bag of loot (one per click; never lockboxes)",
        run = function()
            local n = #B.Openables()
            if n == 0 then error("nothing to open", 0) end
            return { label = string.format(L["Open next (%d)"], n), click = B.OpenNext }
        end })
    TL.Register("butler.opener_status", { kind = "read", desc = "The downtime opener: on or off, items waiting (never lockboxes), free bag slots, in downtime now, stopped by the game",
        run = function()
            local S, G = ns.Settings, ns.Governor
            return { on = autoOn(), waiting = #B.Openables(), free = freePlain(), downtime = G and G.Downtime and G.Downtime() and true or false, blocked = B.autoBlocked and true or false }
        end })
    TL.Register("butler.set_opener", { kind = "action", desc = "Turn the downtime opener on or off (clams and loot crates, one at a time, only in downtime)",
        args = { on = { type = "boolean", req = true } },
        run = function(a) local S = ns.Settings; if not (S and S.Set) then error("settings not loaded", 0) end; S.Set("autoOpen", a.on); if a.on then B.autoBlocked = nil; B.autoStrikes = 0; B.autoSig = nil end; return true end })
    -- F383: the rule chain and the offers (read), the chain's order and on/off (a setting; John may change it, the player can undo it).
    -- Accepting an offer is never a tool: it is the player's own click on John's page.
    local keys = {}
    for i, k in ipairs(B.RULES) do keys[i] = k end
    local function chainView()
        local c, locked = B.Chain(), {}
        for k in pairs(B.LOCKED) do locked[#locked + 1] = k end
        table.sort(locked)
        local off = {}
        for k in pairs(c.off) do off[#off + 1] = k end
        table.sort(off)
        return { order = c.order, off = off, locked = locked }
    end
    TL.Register("butler.rules", { kind = "read", desc = "John's verdict rule chain: the order the rules are tried in, which are off, which cannot be turned off",
        returns = "{ order = {rule...}, off = {rule...}, locked = {rule...} }", run = chainView })
    TL.Register("butler.offers", { kind = "read", desc = "What John offers to learn from your choices (sell or mail rules waiting for your yes or no); item ids only",
        returns = "{ offers = {{ id, kind = 'sell' | 'mail' }} }",
        run = function()
            local out = {}
            for _, o in ipairs(B.Offers()) do out[#out + 1] = { id = o.id, kind = o.kind } end -- the recipient's name stays on this computer
            return { offers = out }
        end })
    -- changing the chain is a button the player clicks (prepare), like the other settings John only proposes; undo is an action (it only restores)
    local function refresh() if B.page and B.page.Refresh then pcall(B.page.Refresh, B.page) end end
    TL.Register("butler.rule_move", { kind = "prepare", desc = "A button that moves one rule of the verdict chain up (negative step) or down (positive); the player clicks it, undoable",
        args = { rule = { type = "enum", values = keys, req = true }, step = { type = "number", req = true } },
        run = function(a)
            if not B.CanMove(a.rule, a.step) then error("that rule cannot move that way", 0) end
            return { label = string.format(L["Move rule: %s"], L[B.RULE_LABEL[a.rule]]), click = function() B.RuleMove(a.rule, a.step); refresh() end }
        end })
    TL.Register("butler.rule_off", { kind = "prepare", desc = "A button that turns one rule of the verdict chain off or on (gear set and quest rules always stay on); the player clicks it, undoable",
        args = { rule = { type = "enum", values = keys, req = true }, off = { type = "boolean", req = true } },
        run = function(a)
            if B.LOCKED[a.rule] then error("that rule cannot be turned off", 0) end
            return { label = string.format(a.off and L["Turn off rule: %s"] or L["Turn on rule: %s"], L[B.RULE_LABEL[a.rule]]), click = function() B.RuleOff(a.rule, a.off); refresh() end }
        end })
    TL.Register("butler.rule_reset", { kind = "prepare", desc = "A button that puts the verdict chain back to John's default order, all rules on; the player clicks it, undoable",
        run = function() return { label = L["Reset John's rules"], click = function() B.RuleReset(); refresh() end } end })
    TL.Register("butler.rule_undo", { kind = "action", desc = "Undo the last change to the verdict chain",
        run = function() if not B.RuleUndo() then error("nothing to undo", 0) end return chainView() end })
    TL.Register("butler.learning_off", { kind = "action", desc = "Turn John's learning from your choices (buyback = keep, hand sales and mails offer a rule) off or on; what he learned stays but does not apply while off",
        args = { off = { type = "boolean", req = true } }, returns = "{ learning }",
        run = function(a) B.SetLearn(not a.off); return { learning = B.LearnOn() } end })
    TL.Register("butler.forget", { kind = "action", desc = "Forget everything John learned from your choices about one item",
        args = { item = { type = "id", req = true } }, returns = "{ forgotten }",
        run = function(a) B.Forget(a.item); return { forgotten = a.item } end })
    local groups = {}
    for k in pairs(B.DEPOSIT) do groups[#groups + 1] = k end
    table.sort(groups)
    TL.Register("butler.prepare_deposit", { kind = "prepare", desc = "At the bank: a button that puts one to-do group (sell, auction, wait, look, dust) in the bank; keep_one leaves one stack of each",
        args = { group = { type = "enum", values = groups, req = true }, keep_one = { type = "boolean" } },
        run = function(a)
            if not bankOpen() then error("open your bank first", 0) end
            return { label = string.format(L["Put %s in the bank"], L[B.LABEL[a.group]]), click = function() B.Deposit(a.group, a.keep_one) end }
        end })
    TL.Register("butler.junk_prefill", { kind = "read", desc = "Whether the Delete popup gets DELETE typed in for items on your junk list (you still click Delete), and the junk list size",
        returns = "{ on, junk }",
        run = function()
            local S, n = ns.Sell, 0
            for _ in pairs(S and S.AutoDB and S.AutoDB().junk or {}) do n = n + 1 end
            return { on = B.PrefillOn(), junk = n }
        end })
    TL.Register("butler.set_junk_prefill", { kind = "action", desc = "Turn the DELETE pre-fill on or off (it only fills the text box; never clicks Delete)",
        args = { on = { type = "boolean", req = true } },
        run = function(a) B.SetPrefill(a.on); return true end })
    return true
end

---------------------------------------------------------------- F181: pre-fill "DELETE" for items on the junk list
-- Deleting stays the player's click. Only the popup's text box is filled (hooksecurefunc on StaticPopup_Show, after the game's own code);
-- Blizzard's Accept button deletes. Only items on the Sell junk list, never soulbound (BoP) or epic and better, never quest popups.
-- Forever: DeleteCursorItem is restricted; nothing here calls it. Taint on the popup is an in-game check (evidence file).
B.PREFILL_WHICH = { DELETE_GOOD_ITEM = true } -- the variant that asks you to type DELETE; the quest variants are never touched
function B.PrefillOn() local v = cdb().deletePrefill; return v == nil or v and true or false end
function B.SetPrefill(on) cdb().deletePrefill = on and true or false end
function B.PrefillOK(quality, bind, listed)
    if not listed then return false end
    quality, bind = num(quality), num(bind)
    if not quality or quality >= 4 then return false end -- epic and better, or unknown: never
    if bind ~= 0 and bind ~= 2 and bind ~= 3 then return false end -- none / on equip / on use only; BoP (1), quest (4), unknown: never
    return true
end
function B.DeletePrefill(which, popup)
    if not B.PREFILL_WHICH[which] or not B.PrefillOn() or type(popup) ~= "table" then return false end
    local kind, id = pc(_G.GetCursorInfo)
    id = kind == "item" and num(id)
    if not id then return false end
    local S = ns.Sell
    local junk = S and S.AutoDB and S.AutoDB().junk
    local _, _, q, _, _, _, _, _, _, _, _, _, _, bind = info(id)
    if not B.PrefillOK(q, bind, type(junk) == "table" and junk[id]) then return false end
    local box = popup.editBox or popup.EditBox
    if not (type(box) == "table" and type(box.SetText) == "function") then return false end
    local ok = pcall(box.SetText, box, tostring(_G.DELETE_ITEM_CONFIRM_STRING or "DELETE"))
    return ok
end
function B.HookDelete()
    if B.deleteHooked or type(_G.hooksecurefunc) ~= "function" or type(_G.StaticPopup_Show) ~= "function" then return false end
    B.deleteHooked = true
    _G.hooksecurefunc("StaticPopup_Show", function(which)
        pcall(function()
            if not B.PREFILL_WHICH[which] then return end
            local _, popup = pc(_G.StaticPopup_Visible, which)
            if popup then B.DeletePrefill(which, popup) end
        end)
    end)
    return true
end

-- the jobs: class spells, planned moves, flips, today's writs, the shopping list, the crafting queue
function B.Jobs()
    local c, jobs, lv = cache(), {}, level()
    local tr = B.Trainer()
    local now = tr and B.SpellsToTrain(tr.services, lv)
    if now and now.n > 0 then
        local cls = pc(_G.UnitClass, "player") or ""
        local where = tr.sub and tr.sub ~= "" and tr.sub ~= tr.zone and string.format(L["%s in %s"], tr.sub, tr.zone or "?") or (tr.zone or "?")
        jobs[#jobs + 1] = { text = string.format(plural(now.n, "Train %d new spell", "Train %d new spells"), now.n) .. " · " .. string.format(L["%s trainer, %s"], cls, where),
            val = coin(now.cost), icon = "Interface\\Icons\\INV_Misc_Book_11", btn = tr.x and L["Take Me There"] or nil,
            onBtn = function() if ns.Marks and ns.Marks.Set then ns.Marks.Set({ { zone = tr.zone, x = tr.x, y = tr.y, label = tostring(tr.npc or (cls .. " trainer")) } }) end end }
    elseif not tr then
        jobs[#jobs + 1] = { text = L["Visit your class trainer once so John knows your spells"], icon = "Interface\\Icons\\INV_Misc_Book_11" }
    end
    local X = ns.Transfer
    local hb = X and X.HandoffNow and X.HandoffNow(meKey(), coin) -- F130: one dismissible hand-off banner, first in the to-do
    if hb then jobs[#jobs + 1] = { text = hb.text, icon = "Interface\\Icons\\INV_Letter_15", btn = L["Dismiss"], onBtn = function() X.DismissHandoff(meKey(), coin); if B.page then B.page:Refresh() end end } end
    for _, t in ipairs(X and X.Lines(X.DB(), meKey(), coin) or {}) do
        local j = { text = t.text, icon = (t.kind == "bank" or t.kind == "sell") and "Interface\\Icons\\INV_Misc_Bag_10" or "Interface\\Icons\\INV_Letter_15" }
        if t.kind == "bank" or t.kind == "sell" then
            j.sub = X.atBank and "" or L["at your bank"]
            if X.atBank then j.btn, j.onBtn = L["Take out planned items"], function() X.TakeOutNext(); if B.page then B.page:Refresh() end end end
        elseif t.kind == "mail" then
            j.sub = X.atMail and "" or L["at a mailbox"]
            if X.atMail then j.btn, j.onBtn = X.MailButtonText(), function() X.PrepareMail() end end
        end
        if t.kind == "sell" then table.insert(jobs, 1, j) else jobs[#jobs + 1] = j end -- planned sales first: not forgotten
    end
    if X and X.atBank and X.CurrentNeeds and #X.CraftShortfall(X.CurrentNeeds(), X.BagCount) > 0 then -- F358: the craft queue's shortfall, from the bank
        local j = { text = L["Get mats for the craft queue"], icon = "Interface\\Icons\\INV_Misc_Bag_10", btn = L["Get mats"],
            onBtn = function() X.GetMats(); if B.page then B.page:Refresh() end end }
        local ss = X.StillShortLines()
        if ss[1] then j.sub = ss[1].text .. (#ss > 1 and string.format(" (+%d)", #ss - 1) or "") end
        jobs[#jobs + 1] = j
    end
    local CH = ns.Chars -- F055: mail about to expire on any character goes before everything (items and gold are lost)
    if CH and CH.ExpiringMail then
        local nowT = num(pc(_G.time)) or 0
        for i, j in ipairs(B.MailJobs(pc(CH.ExpiringMail, nowT) or {}, nowT)) do table.insert(jobs, i, j) end
    end
    for _, j in ipairs(B.SupplyJobs(4)) do jobs[#jobs + 1] = j end -- F171: low supplies and hours left
    local R = ns.PriceRule
    if c.flips == nil then c.flips = R and R.FlipsText and pc(R.FlipsText) or false end
    if c.flips then jobs[#jobs + 1] = { text = c.flips, sub = L["buy under vendor price, sell to a vendor"], icon = "Interface\\Icons\\INV_Misc_Coin_02",
        btn = L["Open Market"], onBtn = goTo("market") } end
    local Sh, F = ns.Shop, ns.Favor
    local lines = Sh and Sh.Lines and pc(Sh.Lines) or {}
    local fd = F and F.Data and pc(F.Data)
    local writs = type(fd) == "table" and fd.writs or {}
    local wl, other = B.SplitShopping(lines, writs)
    if #wl > 0 then
        local w = B.WritsToday(wl, writs, F.Done and pc(F.Done) or {}, priceOf)
        if w.n > 0 then
            jobs[#jobs + 1] = { group = "writs", text = string.format(L["Writs for today: %d (~%s)"], w.n, coin(w.cost)), icon = "Interface\\Icons\\INV_Scroll_03",
                btn = L["Favor & Writs"], onBtn = goTo("favor"),
                children = (function() local t = {}; for _, x in ipairs(w.items) do t[#t + 1] = { text = itemName(x.id), sub = string.format(L["asks for %s"], itemName(x.ask)), icon = select(3, ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(x.id) or nil) } end return t end)() }
        end
    end
    local function toBuy(l) return (num(l.need) or 0) - (num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, l.id, true)) or 0) end
    local sh = B.ShoppingSummary(other, toBuy, function(id) local l; for _, x in ipairs(other) do if x.id == id then l = x end end return adviceOf(id, l and l.need) end, priceOf)
    if sh.n > 0 then
        jobs[#jobs + 1] = { text = string.format(L["Shopping list: %d to buy (~%s)"], sh.n, coin(sh.cost)) .. (sh.wait > 0 and (" · |cffFF9F1C" .. string.format(L["%d say wait"], sh.wait) .. "|r") or ""),
            icon = "Interface\\Icons\\INV_Misc_Bag_08", btn = L["Open Shopping"], onBtn = goTo("shopping") }
    end
    local Q = ns.Queue
    for _, l in ipairs(Q and Q.Items and Q.Items() or {}) do
        jobs[#jobs + 1] = { text = string.format(L["Craft %s"], l.name) .. (l.qty and l.qty > 1 and (" x" .. l.qty) or ""),
            sub = l.orderId and L["for a guild order"] or L["for your own queue"],
            icon = l.itemId and select(3, ns.Panels and ns.Panels.GetItem and ns.Panels.GetItem(l.itemId) or nil) or nil, btn = L["Craft next"],
            onBtn = function() if not (Q.CraftNext and Q.CraftNext()) then pcall(print, "|cffF0B938TorporSim:|r " .. L["Open the profession window to craft."]) end end }
    end
    return jobs
end
-- the to-do's model for this character: {secs, foot, jobs, goals, free}; q: the search
-- F383: the offers as two job rows each: the question with its yes button, then a no-thanks button. Only these clicks make a rule.
function B.OfferJobs(nameOf)
    local jobs = {}
    local function again() if B.page and B.page.Refresh then pcall(B.page.Refresh, B.page) end end
    if not learning() then return jobs end -- learning off: no question (the offer waits)
    for _, o in ipairs(B.Offers()) do
        local name = nameOf and nameOf(o.id) or ("item:" .. o.id)
        local id = o.id
        if o.kind == "mail" then
            jobs[#jobs + 1] = { icon = "Interface\\Icons\\INV_Letter_15", text = string.format(L["Always mail %s to %s?"], tostring(name), tostring(o.to)),
                sub = L["You mailed it there twice by hand"], btn = L["Yes, always"], onBtn = function() B.OfferAnswer(id, true); again() end }
        else
            jobs[#jobs + 1] = { icon = "Interface\\Icons\\INV_Misc_Coin_01", text = string.format(L["Always sell %s?"], tostring(name)),
                sub = L["You sold it to a vendor by hand twice"], btn = L["Yes, always"], onBtn = function() B.OfferAnswer(id, true); again() end }
        end
        jobs[#jobs + 1] = { icon = "Interface\\Icons\\INV_Misc_QuestionMark", text = L["No thanks"], sub = L["John will not ask about this item again"],
            btn = L["No thanks"], onBtn = function() B.OfferAnswer(id, false); again() end }
    end
    return jobs
end
-- F383: "John's rules" rows: one per rule in chain order (click the row: on / off; the button moves it up), then Undo
function B.RuleRows()
    local c, rows = B.Chain(), {}
    local function again() if B.page and B.page.Refresh then pcall(B.page.Refresh, B.page) end end
    for i, k in ipairs(c.order) do
        local key = k
        rows[#rows + 1] = { text = string.format("%d. %s", i, L[B.RULE_LABEL[k]]), icon = "Interface\\Icons\\INV_Misc_Note_01",
            sub = B.LOCKED[k] and L["always on"] or (c.off[k] and L["off: John skips it"] or L["on: click to turn off"]),
            onRow = function() if B.RuleOff(key, not B.Chain().off[key]) then again() end end,
            btn = i >= #B.PINNED + 2 and L["Up"] or nil, onBtn = function() B.RuleMove(key, -1); again() end }
    end
    local function learnRows()
        local on = B.LearnOn()
        rows[#rows + 1] = { key = "learn", text = on and L["Learning from your choices: on"] or L["Learning from your choices: off"], icon = "Interface\\Icons\\INV_Misc_Book_09",
            sub = L["Buyback means keep; two hand sales or mails offer a rule, never applied by itself"], btn = on and L["Turn off"] or L["Turn on"],
            onBtn = function() B.SetLearn(not B.LearnOn()); B.forgetAsk = nil; again() end }
        rows[#rows + 1] = { key = "forget", text = L["Forget my choices"], icon = "Interface\\Icons\\INV_Misc_Note_02",
            sub = B.forgetAsk and L["Click again to forget everything John learned"] or L["Clears what John learned from buybacks, sales and mails"],
            btn = B.forgetAsk and L["Click again"] or L["Forget"],
            onBtn = function() if B.forgetAsk then B.forgetAsk = nil; B.ForgetAll() else B.forgetAsk = true end again() end }
    end
    rows[#rows + 1] = { text = L["Undo the last change"], icon = "Interface\\Icons\\INV_Misc_Note_02", sub = L["One step back"],
        btn = L["Undo"], onBtn = function() B.RuleUndo(); again() end }
    learnRows()
    return rows
end
function B.ToDoData(q)
    local c = cache()
    q = low(q)
    local entries, extra, free, total = B.ReadBags()
    local function factsOf(id) return B.FactsOf(id, extra[id] or {}) end
    local shown, opens, op = {}, {}, {}
    for _, e in ipairs(entries) do
        if q == "" or low(factsOf(e.id).name):find(q, 1, true) then shown[#shown + 1] = e end
        if extra[e.id].open then
            local o = op[e.id]
            if not o then local fx = factsOf(e.id); o = { id = e.id, n = 0, name = fx.name, icon = fx.icon }; op[e.id] = o; opens[#opens + 1] = o end
            o.n = o.n + 1 -- stacks: one open each
        end
    end
    local secs, foot = B.ToDo(shown, factsOf)
    c.goals = c.goals or B.ReadGoals()
    local jobs = B.Jobs()
    for i, j in ipairs(B.OfferJobs(function(id) local fx = factsOf(id); return fx and fx.name end)) do table.insert(jobs, i, j) end
    local blocked = B.UseBlocked()
    for i, j in ipairs(B.BagJobs(free, total, opens)) do
        if j.btn and blocked then j.btn, j.onBtn, j.sub = nil, nil, blocked end -- a use would sell, bank or attach it here
        table.insert(jobs, i, j) -- F085: space and openables first
    end
    return { secs = secs, foot = foot, jobs = jobs, goals = c.goals, free = free, total = total }
end

---------------------------------------------------------------- Baganator (its public API: Baganator.API.RegisterCornerWidget)
B.marks = {}
local MARK = { sell = { "$", "F0B938", "To sell" }, upgrade = { "+", "4CC26A", "Upgrade" }, keep = { "K", "3FA7FF", "Keep" }, dust = { "~", "9AA0AD", "Gathering dust" } }
-- recompute the marks for the bags; Baganator redraws its buttons
function B.RefreshMarks()
    local entries, extra = B.ReadBags()
    local marks, seen = {}, {}
    for _, e in ipairs(entries) do
        if not seen[e.id] then seen[e.id] = true; marks[e.id] = B.MarkFor(B.FactsOf(e.id, extra[e.id] or {})) end
    end
    B.marks = marks
    local API = type(_G.Baganator) == "table" and _G.Baganator.API
    if API and API.RequestItemButtonsRefresh then pcall(API.RequestItemButtonsRefresh) end
end
function B.HookBaganator()
    local API = type(_G.Baganator) == "table" and _G.Baganator.API
    if B.baganator or not (API and type(API.RegisterCornerWidget) == "function") then return false end
    B.baganator = pcall(API.RegisterCornerWidget, L["TorporSim: to sell / upgrade / keep"], "torporsim_john",
        function(fs, d)
            local m = MARK[type(d) == "table" and B.marks[d.itemID] or ""]
            if not m then return false end
            fs:SetText("|cff" .. m[2] .. m[1] .. "|r")
            return true
        end,
        function(button)
            local fs = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
            fs.sizeFont = true
            return fs
        end, { corner = "top_left", priority = 1 })
    if B.baganator then pcall(B.RefreshMarks) end
    return B.baganator
end

---------------------------------------------------------------- the page

function B.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    pcall(f.SetScript, f, "OnHide", B.PageHidden)
    local V = { view = "todo", rows = {}, closed = { rules = true }, open = {}, chips = {}, q = "", listMode = false }
    f.V = V
    -- view buttons: To-do | Bags | Bank | Everyone
    local VIEWS = { { "todo", "To-do" }, { "bags", "Bags" }, { "bank", "Bank" }, { "all", "Everyone" } }
    local vb = {}
    for i, v in ipairs(VIEWS) do
        local b = Th.Button(f, L[v[2]], 72, function() f:SetView(v[1]); f:Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", 6 + (i - 1) * 76, -4)
        vb[v[1]] = b
    end
    local ok, sb = pcall(_G.CreateFrame, "EditBox", nil, f, "InputBoxTemplate")
    if not ok then sb = _G.CreateFrame("EditBox", nil, f) end
    sb:SetSize(180, 20); sb:SetAutoFocus(false); sb:SetPoint("TOPRIGHT", -12, -4)
    local sbHint = Th.Text(f, "", Th.C.muted); sbHint:SetPoint("RIGHT", sb, "LEFT", -6, 0)
    sb:SetScript("OnTextChanged", function(self) V.q = self:GetText() or ""; f:Refresh() end)
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local goalsB = Th.Button(f, "", 60, function() V.goalsMode = not V.goalsMode; f:Refresh() end, false, 20) -- F148: every character's goals (Everyone only)
    goalsB.tip = L["Gold, item and kill goals of every character"]
    local modeB = Th.Button(f, "", 60, function() V.listMode = not V.listMode; f:Refresh() end, false, 20)
    modeB:SetPoint("RIGHT", sbHint, "LEFT", -6, 0)
    modeB.tip = L["Grid or list (item, character, count)"]
    goalsB:SetPoint("RIGHT", modeB, "LEFT", -6, 0)
    -- to-do header: purse, the goals bar, "3 of 4 met"
    local purse = Th.Text(f, "", Th.C.text, true); purse:SetPoint("TOPLEFT", 8, -32)
    local metT = Th.Text(f, "", Th.C.muted); metT:SetPoint("TOPRIGHT", -12, -32)
    local segs, segBox = {}, _G.CreateFrame("Frame", nil, f)
    segBox:SetHeight(6); segBox:SetPoint("TOPLEFT", 8, -50); segBox:SetPoint("TOPRIGHT", -12, -50)
    -- chips (bag views), two rows
    local chipB = {}
    for i, c in ipairs(B.CHIPS) do
        local b = Th.Button(f, "", 10, nil, false, 20)
        function b.paint()
            b:SetText((V.chips[c[1]] and "|cffF0B938" or "") .. L[c[2]] .. (V.chips[c[1]] and "|r" or ""))
            local w = b:GetFontString() and num(b:GetFontString():GetStringWidth())
            b:SetWidth(min(160, floor((w or #c[2] * 6) + 20)))
        end
        b:SetScript("OnClick", function() V.chips[c[1]] = (not V.chips[c[1]]) or nil; b.paint(); f:Refresh() end)
        b.paint()
        chipB[i] = b
    end
    -- chips flow over as many rows as the width needs; -> the y under the last row
    local function flowChips()
        local w = (num(f:GetWidth()) or 576) - 12
        local x, y = 6, -30
        for _, b in ipairs(chipB) do
            local bw = num(b:GetWidth()) or 60
            if x > 6 and x + bw > w then x, y = 6, y - 24 end
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, y)
            x = x + bw + 6
        end
        return y - 20
    end
    -- the one list: section heads, items, jobs, goals, grid lines, search rows
    local function makeRow(p)
        local r = Th.Row(p, 24)
        r.btn = Th.Button(r, "", 96, nil, false, 18); r.btn:SetPoint("RIGHT", r.val, "LEFT", -6, 0); r.btn:Hide()
        r.bar = Th.Bar(r, 120, 6); r.bar:SetPoint("RIGHT", r.val, "LEFT", -8, 0); r.bar:Hide()
        r:SetScript("OnClick", function(self)
            local d = self.d
            if not d then return end
            if d.more then V.jobsAll = true; f:Refresh()
            elseif d.group then V.open[d.group] = not V.open[d.group] or nil; f:Refresh()
            elseif d.head and d.key then V.closed[d.key] = not V.closed[d.key] or nil; f:Refresh()
            elseif d.onRow then d.onRow() end
        end)
        return r
    end
    local function render(r, i)
        local d = V.rows[i]
        r.d = d
        r.tip = d.tip
        r.btn:Hide(); r.bar:Hide()
        r.name:SetWidth(d.head and 360 or 230)
        if d.head then
            r.icon:Hide()
            r.name:SetText("|cffF0B938" .. (V.closed[d.key] and "+ " or "- ") .. d.text:upper() .. "|r  |cff9AA0AD" .. (d.count or "") .. "|r")
            r.sub:SetText(""); r.val:SetText(d.val or "")
            if d.btn then r.btn:SetText(d.btn); r.btn:SetScript("OnClick", d.onBtn); r.btn.tip = d.btnTip; r.btn:Show() end
            return
        end
        r.icon:Show(); r.icon:SetItem(d.icon or QMARK, d.quality)
        r.name:SetText(d.text or ""); r.sub:SetText(d.sub or ""); r.val:SetText(d.val or "")
        if d.btn then r.btn:SetText(d.btn); r.btn:SetScript("OnClick", d.onBtn); r.btn:Show() end
        if d.goal then r.bar:Show(); r.bar:Set(d.goal.have, d.goal.cost) end
    end
    local list = P.NewList(f, "TorporSimButlerList", 12, 24, makeRow, render, 4, -60, 600).fill(22, 30)
    -- the bag grid (Bags, Bank, Everyone): groups flowed side by side (B.Flow), icons 40 -> 34 -> 30 px to fit; a scroll frame only
    -- scrolls when even 30 px does not fit
    local function onCell(self, button)
        local fx = self.f
        if not fx then return end
        if button ~= "RightButton" then
            if pc(_G.IsShiftKeyDown) then V.sel[fx.id] = (not V.sel[fx.id]) or nil; f:Refresh(); return end -- shift-click: select for "Send selected to..."
            local link = fx.link
            if link and _G.HandleModifiedItemClick then pcall(_G.HandleModifiedItemClick, link) end
            return
        end
        if pc(_G.InCombatLockdown) then return end
        local MF = _G.MerchantFrame
        local act = B.ClickAction(fx, { merchant = MF and pc(MF.IsShown, MF) or false, ah = ns.AH and ns.AH.open or false })
        if act == "vendor" then B.SellToVendor(fx.id)
        elseif act == "post" then local A = ns.AuctionTools; if A and A.SellAll then A.SellAll(fx.id, { price = fx.price }) end
        else f:Pick({ fx.id }) end
    end
    local function cellTip(self)
        local T, fx = _G.GameTooltip, self.f
        if not (T and fx) then return end
        T:SetOwner(self, "ANCHOR_RIGHT")
        if not pc(T.SetItemByID, T, fx.id) then T:AddLine(fx.name or ("item:" .. fx.id), 1, 1, 1) end
        T:AddLine(" ")
        T:AddLine("John: " .. B.Verdict(fx, coin), 0.94, 0.73, 0.22, true)
        local each = unit(fx)
        if each > 0 then T:AddLine(string.format(L["Value: %s each, %s for %d"], coin(each), coin(each * (self.count or 1)), self.count or 1), 1, 1, 1, true) end
        if self.who then T:AddLine(self.who, 0.6, 0.63, 0.68, true) end
        local act = B.Categorize(fx)
        if act == "sell" then T:AddLine(L["Right-click at a merchant: sell it"], 0.3, 0.76, 0.42, true)
        elseif act == "auction" then T:AddLine(L["Right-click at the auction house: post it at John's price"], 0.3, 0.76, 0.42, true) end
        T:AddLine(L["Right-click: send to another character. Shift-click: select several."], 0.6, 0.63, 0.68, true)
        T:Show()
    end
    local gsf = _G.CreateFrame("ScrollFrame", "TorporSimButlerGridScroll", f, "UIPanelScrollFrameTemplate")
    local canvas = _G.CreateFrame("Frame", nil, gsf)
    canvas:SetSize(600, 300); gsf:SetScrollChild(canvas)
    local heads, cells = {}, {}
    local function head(i)
        if heads[i] then return heads[i] end
        local h = _G.CreateFrame("Button", nil, canvas)
        h:SetHeight(B.HEAD_H)
        h.t = Th.Heading(h, "", 11); h.t:SetPoint("LEFT", 0, 0); h.t:SetWordWrap(false)
        h:SetScript("OnClick", function(self) if self.key then V.closed[self.key] = not V.closed[self.key] or nil; f:Refresh() end end)
        heads[i] = h
        return h
    end
    local function cell(i)
        if cells[i] then return cells[i] end
        local c = _G.CreateFrame("Button", nil, canvas)
        c.ic = Th.Icon(c, B.CELL); c.ic:SetAllPoints()
        c.n = c:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); c.n:SetPoint("BOTTOMRIGHT", -2, 2); c.n:SetJustifyH("RIGHT")
        pcall(c.RegisterForClicks, c, "LeftButtonUp", "RightButtonUp")
        c:SetScript("OnClick", onCell)
        c:SetScript("OnEnter", cellTip)
        c:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        cells[i] = c
        return c
    end
    -- groups -> positions on the canvas (only what is shown gets a frame; pooled)
    local function paintGrid(groups)
        local w, h = num(gsf:GetWidth()) or 600, num(gsf:GetHeight()) or 300
        V.flowW = w
        local fl = B.Flow(groups, w, h)
        V.flow = fl
        local nh, nc = 0, 0
        local step = fl.cell + B.GAP
        for _, pl in ipairs(fl.places) do
            local g = pl.g
            nh = nh + 1
            local hd = head(nh)
            hd.key = "g:" .. g.key
            hd.t:SetText((V.closed[hd.key] and "+ " or "- ") .. B.GroupHead(g, coin))
            hd:ClearAllPoints(); hd:SetPoint("TOPLEFT", canvas, "TOPLEFT", pl.x, -pl.y); hd:SetWidth(pl.w); hd:Show()
            if not g.closed then
                for k, it in ipairs(g.items) do
                    nc = nc + 1
                    local c = cell(nc)
                    local col, row = (k - 1) % pl.cols, floor((k - 1) / pl.cols)
                    c:ClearAllPoints(); c:SetPoint("TOPLEFT", canvas, "TOPLEFT", pl.x + col * step, -(pl.y + B.HEAD_H + row * step))
                    c:SetSize(fl.cell, fl.cell)
                    c.f, c.who, c.count = it.f, it.who, it.n
                    c.n:SetText(it.n > 1 and tostring(it.n) or "")
                    c.ic:SetItem(it.f.icon or QMARK, V.sel[it.id] and 5 or it.f.quality)
                    if c.ic.SetBackdropBorderColor and V.sel[it.id] then c.ic:SetBackdropBorderColor(1, 0.82, 0, 1) end
                    c:Show()
                end
            end
        end
        for i = nh + 1, #heads do heads[i]:Hide() end
        for i = nc + 1, #cells do cells[i]:Hide() end
        canvas:SetSize(w, max(fl.height, 1))
    end
    if gsf.HookScript then gsf:HookScript("OnSizeChanged", function() if V.view ~= "todo" and V.groups then paintGrid(V.groups) end end) end
    -- footer bar
    local footBar = Th.Panel(f, Th.C.panel2, Th.C.border)
    footBar:SetPoint("BOTTOMLEFT", 2, 2); footBar:SetPoint("BOTTOMRIGHT", -2, 2); footBar:SetHeight(24)
    local goldB = Th.Button(footBar, L["Send gold..."], 90, function() f:Pick(nil, true) end, false, 20); goldB:SetPoint("RIGHT", -2, 0)
    goldB.tip = L["Plan gold for another character: it is filled into the mail when you are at a mailbox on the sender"]
    local selB = Th.Button(footBar, L["Send selected to..."], 150, function() local ids = {}; for id in pairs(V.sel) do ids[#ids + 1] = id end; table.sort(ids); f:Pick(ids) end, true, 20)
    selB:SetPoint("RIGHT", goldB, "LEFT", -4, 0)
    f.foot = Th.Text(footBar, "", Th.C.text); f.foot:SetPoint("LEFT", 8, 0); f.foot:SetPoint("RIGHT", selB, "LEFT", -8, 0); f.foot:SetWordWrap(false)
    V.sel, V.src = {}, {}

    -- "Send to...": a small panel over the page (no window). ids: items (their facts and sources from the last bag view); gold: gold mode
    local pk = Th.Panel(f, Th.C.bg, Th.C.gold)
    pk:SetSize(300, 236); pk:SetPoint("CENTER"); pcall(pk.SetFrameLevel, pk, (num(pc(f.GetFrameLevel, f)) or 1) + 20); pk:EnableMouse(true); pk:Hide()
    pk.title = Th.Heading(pk, "", 13); pk.title:SetPoint("TOPLEFT", 10, -10); pk.title:SetPoint("RIGHT", -34, 0); pk.title:SetWordWrap(false)
    local pkX = Th.Button(pk, "X", 22, function() pk:Hide() end, false, 20); pkX:SetPoint("TOPRIGHT", -6, -6)
    pk.from = Th.Button(pk, "", 280, nil, false, 20); pk.from:SetPoint("TOPLEFT", 10, -34)
    pk.from.tip = L["Click: the next character or place that has it"]
    local okq, qb = pcall(_G.CreateFrame, "EditBox", nil, pk, "InputBoxTemplate")
    if not okq then qb = _G.CreateFrame("EditBox", nil, pk) end
    qb:SetSize(70, 20); qb:SetAutoFocus(false); qb:SetPoint("TOPLEFT", 16, -60); pcall(qb.SetNumeric, qb, true)
    pk.qlab = Th.Text(pk, "", Th.C.muted); pk.qlab:SetPoint("LEFT", qb, "RIGHT", 8, 0)
    pk.warn = Th.Text(pk, "", Th.C.text); pk.warn:SetPoint("TOPLEFT", 10, -86); pk.warn:SetPoint("RIGHT", -10, 0); pk.warn:SetWordWrap(true)
    pk.dest = {}
    function f.Pick(_, ids, gold)
        local X = ns.Transfer
        if not X then return end
        local chars = X.Chars()
        local srcs
        if gold then
            srcs = { { key = meKey(), name = pc(_G.UnitName, "player") or "?" } } -- you first, then the alts it can mail to
            for _, c in ipairs(X.Destinations(chars, meKey())) do srcs[#srcs + 1] = c end
        else
            if not ids or #ids == 0 then return end
            srcs = V.src[ids[1]] or {}
        end
        pk.ids, pk.gold, pk.si, pk.srcs = ids, gold, 1, srcs
        local function paint()
            local s = pk.srcs[pk.si]
            local from = s and s.key
            pk.from:SetText(s and string.format(L["From: %s%s"], s.name, s.place and (" (" .. L[s.place] .. ")") or "") or L["From: ?"])
            local warn = {}
            if gold then
                pk.title:SetText(L["Send gold to..."]); pk.qlab:SetText(L["gold"]); qb:Show()
            elseif #ids == 1 then
                local fx = V.facts and V.facts[ids[1]] or {}
                pk.title:SetText(string.format(L["Send %s to..."], fx.name or ("item:" .. ids[1]))); qb:Show()
                pk.qlab:SetText(string.format(L["of %d"], s and s.n or 0))
                local dflt = tostring(s and s.n or 1) -- a value the player typed stays; only the untouched default follows the source
                if not qb:HasFocus() and (qb:GetText() == "" or qb:GetText() == pk.auto) then qb:SetText(dflt); pk.auto = dflt end
                local ok, why = X.Mailable(fx)
                if not ok then warn[#warn + 1] = "|cffD92B2B" .. why .. "|r" end
            else
                pk.title:SetText(string.format(L["Send %d selected to..."], #ids)); qb:Hide(); pk.qlab:SetText(L["all of each, from where each has most"])
                for _, id in ipairs(ids) do local ok, why = X.Mailable(V.facts and V.facts[id] or {}); if not ok then warn[#warn + 1] = "|cffD92B2B" .. ((V.facts[id] or {}).name or id) .. ": " .. why .. "|r" end end
            end
            if not gold then warn[#warn + 1] = string.format(L["Postage: %s per stack attached. Nothing is sent until you press Send at a mailbox."], coin(X.POSTAGE)) end
            pk.warn:SetText(table.concat(warn, "\n"))
            local dests = from and X.Destinations(chars, from) or {}
            -- F362: the alts that need it (queued craft, skill-up, mail mark) first, in gold, the reason on the tooltip; my own bags only
            local sug = {}
            if not gold and #ids == 1 and from == meKey() and s and X.Mailable(V.facts and V.facts[ids[1]] or {}) then
                local okS, list = pcall(X.Suggest, ids[1], s.n, X.SuggestCtx())
                for _, g in ipairs(okS and list or {}) do sug[g.key] = g end
                if next(sug) then
                    local first, rest = {}, {}
                    for _, g in ipairs(okS and list or {}) do first[#first + 1] = { key = g.key, name = g.name } end
                    for _, d in ipairs(dests) do if not sug[d.key] then rest[#rest + 1] = d end end
                    for _, d in ipairs(rest) do first[#first + 1] = d end
                    dests = first
                end
            end
            for i = 1, max(#dests, #pk.dest) do
                local b = pk.dest[i]
                if not b and i <= #dests then
                    b = Th.Button(pk, "", 136, nil, true, 20); pk.dest[i] = b
                    b:SetPoint("TOPLEFT", 10 + ((i - 1) % 2) * 142, -144 - floor((i - 1) / 2) * 24)
                end
                if b and i <= #dests and i <= 6 then
                    local d = dests[i]
                    local g = sug[d.key]
                    if g then
                        local ws = {}
                        for w in g.why:gmatch("[^,]+") do ws[#ws + 1] = L[X.SHORTCUT_WHY[w] or w] end
                        b:SetText("|cffF0B938" .. d.name .. "|r"); b.tip = string.format(L["Needs it: %s (%.0f to send)"], table.concat(ws, ", "), g.qty)
                    else b:SetText(d.name); b.tip = nil end
                    b:Show()
                    b:SetScript("OnClick", function()
                        local jobs, errs = X.DB(), {}
                        if gold then
                            local _, why = X.PlanGold(jobs, { gold = (num(qb:GetText()) or 0) * 10000, from = from, to = d.key, at = pc(_G.time) }, chars)
                            if why then errs[#errs + 1] = why end
                        else
                            for _, id in ipairs(ids) do
                                local ss = #ids == 1 and s or (V.src[id] or {})[1]
                                local typed = qb:GetText()
                                local mine = typed ~= "" and typed ~= pk.auto -- the player typed a quantity: it wins over the suggestion
                                local qty = #ids == 1 and ((not mine and sug[d.key] and sug[d.key].qty) or num(typed)) or (ss and ss.n)
                                if ss then
                                    local _, why = X.Plan(jobs, { item = id, qty = min(qty or 0, ss.n), from = ss.key, place = ss.place, to = d.key, at = pc(_G.time) }, V.facts[id] or {}, chars)
                                    if why then errs[#errs + 1] = ((V.facts[id] or {}).name or id) .. ": " .. why end
                                end
                            end
                        end
                        if #errs > 0 then pk.warn:SetText("|cffD92B2B" .. table.concat(errs, "\n") .. "|r"); return end
                        V.sel = {}
                        pk:Hide(); f:Refresh()
                    end)
                elseif b then b:Hide() end
            end
            if #dests == 0 then pk.warn:SetText(pk.warn:GetText() .. "\n" .. L["No other character on this realm and faction yet: log in on it once."]) end
        end
        pk.from:SetScript("OnClick", function() pk.si = pk.si % max(1, #pk.srcs) + 1; paint() end)
        pk.auto = nil
        qb:SetText("")
        paint(); pk:Show()
    end

    function f.SetView(_, v) V.view = v end

    local function paintHeader(goals, met)
        local bag = V.view ~= "todo"
        for _, b in ipairs(chipB) do if bag then b:Show() else b:Hide() end end
        if bag then
            local top = flowChips() - 10 -- padding under the chips: the first group head never sits under them
            for _, sf in ipairs({ gsf, list.sf }) do
                sf:ClearAllPoints(); sf:SetPoint("TOPLEFT", f, "TOPLEFT", 4, top); sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 30)
            end
        else
            list.sf:ClearAllPoints(); list.sf:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -60); list.sf:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 30)
        end
        if bag then purse:Hide(); metT:Hide(); segBox:Hide(); modeB:Show() else purse:Show(); metT:Show(); segBox:Show(); modeB:Hide() end
        for k, b in pairs(vb) do b:SetText((k == V.view and "|cffF0B938" or "") .. L[({ todo = "To-do", bags = "Bags", bank = "Bank", all = "Everyone" })[k]] .. (k == V.view and "|r" or "")) end
        sbHint:SetText(V.view == "todo" and L["Search your bags"] or L["Search all your characters"])
        modeB:SetText(V.listMode and L["Grid"] or L["List"])
        goalsB:SetText((V.goalsMode and "|cffF0B938" or "") .. L["Goals"] .. (V.goalsMode and "|r" or ""))
        if V.view == "all" then goalsB:Show() else goalsB:Hide() end
        if bag then return end
        purse:SetText(string.format(L["Purse: %s"], coin(pc(_G.GetMoney) or 0)))
        metT:SetText(#goals > 0 and string.format(L["%d of %d met"], met, #goals) or "")
        local w = (num(segBox:GetWidth()) or 400)
        local sw = #goals > 0 and (w - (#goals - 1) * 3) / #goals or w
        for i = 1, max(#goals, #segs) do
            local t = segs[i]
            if not t and i <= #goals then t = Th.Fill(segBox, Th.C.panel2); segs[i] = t end
            if t then
                if i <= #goals then
                    local c = goals[i].ready and Th.C.green or Th.C.panel2
                    t:SetVertexColor(c[1], c[2], c[3], 1); t:ClearAllPoints(); t:SetPoint("TOPLEFT", (i - 1) * (sw + 3), 0); t:SetSize(max(1, sw), 6); t:Show()
                else t:Hide() end
            end
        end
    end

    local function todoRows()
        local rows = {}
        local d = B.ToDoData(V.q)
        V.free = d.free
        -- jobs: at most 15 rows, then "Show N more"; the writs group opens to its writs
        local jobs = {}
        for _, j in ipairs(d.jobs) do
            jobs[#jobs + 1] = j
            if j.group then
                j.text = (V.open[j.group] and "- " or "+ ") .. j.text:gsub("^[+-] ", "")
                if V.open[j.group] then for _, ch in ipairs(j.children or {}) do jobs[#jobs + 1] = ch end end
            end
        end
        jobs = B.CapJobs(jobs, 15, V.jobsAll)
        rows[#rows + 1] = { head = true, key = "jobs", text = L["Jobs"], count = #d.jobs }
        if not V.closed.jobs then for _, j in ipairs(jobs) do rows[#rows + 1] = j end end
        for _, s in ipairs(B.SECTIONS) do
            local sec = d.secs[s[1]]
            if s[1] ~= "jobs" and sec.count > 0 then
                local val = B.MoveText(s[1]) or ((s[1] == "sell" or s[1] == "auction" or s[1] == "wait") and coin(sec.total) or "")
                local hd = { head = true, key = s[1], text = L[s[2]], count = sec.count, val = val }
                local X = ns.Transfer
                if B.DEPOSIT[s[1]] and X and X.atBank then -- F085: one click puts the whole group in the bank (Ctrl: keep one stack of each)
                    hd.btn, hd.btnTip = L["To bank"], L["Put this whole group in the bank. Ctrl-click: keep one stack of each."]
                    hd.onBtn = function() B.Deposit(s[1], pc(_G.IsControlKeyDown) and true or false); f:Refresh() end
                end
                if s[1] == "disenchant" and sec.count > 0 and ns.Disenchant and ns.Disenchant.PrepareNext then -- F393: one stack per click, the page's button casts
                    hd.btn, hd.btnTip = L["Disenchant next"], L["Shows the next stack on the Disenchant page. The button there casts Disenchant: one click for each."]
                    hd.onBtn = function() B.PrepareDisenchant() end
                end
                rows[#rows + 1] = hd
                if not V.closed[s[1]] then
                    for _, it in ipairs(sec.items) do
                        local fx = it.f
                        local sub
                        if s[1] == "sell" then sub = L["Vendor pays more"]
                        elseif s[1] == "auction" then sub = string.format(L["Auction: you get about %s each"], coin(it.each))
                        elseif s[1] == "mail" or s[1] == "disenchant" then sub = B.Verdict(fx, coin)
                        elseif s[1] == "wait" and ns.Sell.WaitText then sub = ns.Sell.WaitText(fx, coin)
                        elseif s[1] == "quest" then sub = fx.questNeed and string.format(L["%s needs %d more"], fx.questNeed.title, fx.questNeed.more) or (fx.questStart and L["Starts a quest"]) or L["Quest item"]
                        elseif s[1] == "look" then sub = fx.upgrade and string.format(L["Possible upgrade (+%.1f)"], fx.gain or 0) or L["Binds when equipped: worth checking"]
                        elseif s[1] == "keep" then sub = fx.why or L["Keep"]
                        elseif s[1] == "dust" then sub = string.format(L["In your bags %d+ days, nothing to do with it"], B.DUST_DAYS) end
                        rows[#rows + 1] = { text = (fx.name or ("item:" .. it.id)) .. (it.n > 1 and (" x" .. it.n) or ""), sub = sub, icon = fx.icon, quality = fx.quality,
                            val = (it.total > 0 and s[1] ~= "keep") and coin(it.total) or "" }
                    end
                end
            end
        end
        local goals, met = B.Goals(num(pc(_G.GetMoney)) or 0, d.goals)
        rows[#rows + 1] = { head = true, key = "goals", text = L["Gold goals"], count = B.GoldHeadCount(met, #goals) }
        if not V.closed.goals then
            for _, g in ipairs(goals) do
                local away = g.away and g.away > 0 and string.format(plural(g.away, "%d level away", "%d levels away"), g.away) or g.detail
                rows[#rows + 1] = { text = g.label, sub = string.format("%s / %s%s", coin(g.have), coin(g.cost), away and (" · " .. away) or ""), goal = g,
                    val = B.GoalText(g, coin), icon = g.key == "riding" and "Interface\\Icons\\Ability_Mount_RidingHorse" or g.key == "spells" and "Interface\\Icons\\INV_Misc_Book_11" or "Interface\\Icons\\INV_Misc_Note_01" }
                local link = g.key == "riding" and B.MountLink and B.MountLink()
                if link then rows[#rows].btn, rows[#rows].onBtn = link[1], link[2] end
            end
        end
        if not V.closed.goals then
            local o, own = B.GoalOpts()
            for _, p in ipairs(B.FarmProgress(B.SnapMe() or {}, own, o)) do rows[#rows + 1] = B.FarmRow(p) end
        end
        -- F383: John's verdict rules (closed until you open it): the order is the priority; Reset puts the default back
        rows[#rows + 1] = { head = true, key = "rules", text = L["John's rules"], count = L["the order John decides in"], btn = L["Reset"],
            btnTip = L["Put the rules back in John's order, all on"], onBtn = function() B.RuleReset(); f:Refresh() end }
        if not V.closed.rules then for _, r in ipairs(B.RuleRows()) do rows[#rows + 1] = r end end
        f.foot:SetText(string.format(plural(d.foot.items, "To sell: %d item, %s", "To sell: %d items, %s"), d.foot.items, coin(d.foot.total)))
        return rows, goals, met
    end

    local function bagRows()
        local C = ns.Chars
        if C and C.Save then pcall(C.Save) end
        local chars = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.chars or {}
        local entries = B.Entries(chars, V.view, meKey())
        local function factsOf(id) return B.FactsOf(id) end
        local function nameOf(id) return factsOf(id).name end
        local rows = {}
        V.isGrid = false
        V.facts, V.src = setmetatable({}, { __index = function(_, id) return factsOf(id) end }), setmetatable({}, { __index = function(t, id) local s = B.Sources(entries, id); rawset(t, id, s); return s end })
        if V.view == "all" and V.goalsMode then
            B.SnapMe()
            local F = ns.Farms
            for _, a in ipairs(B.AltGoals(chars, meKey(), F and F.Own and pc(F.Own) or {})) do
                rows[#rows + 1] = { head = true, key = "gc:" .. a.key, text = a.name, count = B.MetText(a) }
                if not V.closed["gc:" .. a.key] then
                    for _, g in ipairs(a.gold) do
                        rows[#rows + 1] = { text = g.label, sub = string.format("%s / %s", coin(g.have), coin(g.cost)), goal = g, val = B.GoalText(g, coin), icon = B.GoalIcon(g) }
                    end
                    for _, p in ipairs(a.farm) do rows[#rows + 1] = B.FarmRow(p) end
                end
            end
            if #rows == 0 then rows[1] = { text = L["No goals saved yet: log in on each character once"], sub = "", val = "", icon = QMARK } end
            V.isGrid = false
        elseif V.listMode or (V.view == "all" and V.q ~= "") then
            for _, r in ipairs(B.Search(entries, V.q, nameOf)) do
                local fx = factsOf(r.id)
                if not next(V.chips) or (function() for k in pairs(V.chips) do if B.Chip(k, fx, r.n) then return true end end end)() then
                    rows[#rows + 1] = { text = r.name, sub = r.char, val = tostring(r.n), icon = fx.icon, quality = fx.quality }
                end
            end
        else
            local q = low(V.q)
            local shown = {}
            for _, e in ipairs(entries) do if q == "" or low(nameOf(e.id)):find(q, 1, true) then shown[#shown + 1] = e end end
            local groups = B.Grid(shown, factsOf, V.chips)
            for _, g in ipairs(groups) do g.closed = V.closed["g:" .. g.key] end
            V.groups, V.isGrid = groups, true
        end
        local C2 = ns.Chars -- F055 vault totals: gold, items in bags and banks, rested characters (the most rested first)
        local t = C2 and C2.Totals and C2.Totals(chars) or { gold = 0, items = 0, rested = 0 }
        local _, _, free, total = B.ReadBags()
        local lv = B.SpaceLevel(free, total)
        local foot = string.format(L["Free: %s · Gold: %s · All characters: %s"], (lv == "full" and "|cffD92B2B" or lv == "low" and "|cffFF9F1C" or "") .. free .. (lv and "|r" or ""), coin(pc(_G.GetMoney) or 0), coin(t.gold))
        if V.view == "all" then -- the account's vault in one line (this character's free slots and gold are on Bags)
            foot = string.format(L["All characters: %s"], coin(t.gold)) .. " · " .. string.format(plural(t.items, "%.0f item", "%.0f items"), t.items)
                .. (t.top and (" · " .. string.format(L["rested: %s %.0f%%"], t.top.name, t.top.pct)) or "")
        end
        f.foot:SetText(foot)
        return rows
    end

    function f.Refresh()
        local okR, err = pcall(function()
            local goals, met = {}, 0
            V.isGrid = false
            if V.view == "todo" then V.rows, goals, met = todoRows()
            else
                local rows = bagRows()
                if V.isGrid then V.grows, V.rows = rows, {} else V.rows, V.grows = rows, {} end
            end
            paintHeader(goals, met)
            list.show(not V.isGrid)
            if V.isGrid then gsf:Show() else gsf:Hide() end
            list.update(#V.rows) -- grid views: 0 rows, so a later scroll/resize repaint never renders a stale count against an empty V.rows
            if V.isGrid then paintGrid(V.groups) end
            if next(V.sel) and V.view ~= "todo" then selB:Show() else selB:Hide() end
        end)
        if not okR and ns.Log and ns.Log.Error then pcall(ns.Log.Error, "Butler", err) end
        if not okR then f.foot:SetText("|cffD92B2B" .. tostring(err) .. "|r") end
    end
    B.page = f
    return f
end

---------------------------------------------------------------- wiring
B.WINDOW_EVENT = { MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false }, MERCHANT_SHOW = { "vendor", true }, MERCHANT_CLOSED = { "vendor", false },
    AUCTION_HOUSE_SHOW = { "ah", true }, AUCTION_HOUSE_CLOSED = { "ah", false }, TRADE_SHOW = { "trade", true }, TRADE_CLOSED = { "trade", false },
    BANKFRAME_OPENED = { "bank", true }, GUILDBANKFRAME_OPENED = { "guildbank", true }, GUILDBANKFRAME_CLOSED = { "guildbank", false }, TRADE_SKILL_SHOW = { "craft", true },
    BANKFRAME_CLOSED = { "bank", false, true }, TRADE_SKILL_CLOSE = { "craft", false, true } } -- third: the event is also handled below
if _G.CreateFrame then
    pcall(function()
        local fr = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "TRAINER_SHOW", "TRAINER_UPDATE", "BAG_UPDATE_DELAYED", "OWNED_AUCTIONS_UPDATED",
            "QUEST_LOG_UPDATE", "SKILL_LINES_CHANGED", "TRADE_SKILL_CLOSE", "PLAYER_LEVEL_UP",
            "ITEM_LOCK_CHANGED", "BANKFRAME_CLOSED", "PLAYER_REGEN_DISABLED", "PLAYER_LOGOUT", "PLAYER_ENTERING_WORLD", "MAIL_SEND_SUCCESS", "MAIL_FAILED",
            "MAIL_SHOW", "MAIL_CLOSED", "MERCHANT_SHOW", "MERCHANT_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "TRADE_SHOW", "TRADE_CLOSED",
            "BANKFRAME_OPENED", "TRADE_SKILL_SHOW", "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED" }) do pcall(fr.RegisterEvent, fr, e) end
        local queued = false
        fr:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Butler.OnEvent", function(_, e, a1)
            local wk = B.WINDOW_EVENT[e]
            if wk then B.NoteWindow(wk[1], wk[2], num(pc(_G.GetTime)) or 0); if not wk[3] then return end end -- F396: arrivals from these windows never finish a goal
            if e == "BAG_UPDATE_DELAYED" then pc(function() B.GoalSettle(B.SnapMe(), num(pc(_G.GetTime)) or 0) end) end
            if e == "BAG_UPDATE_DELAYED" then pcall(B.SupplyRead) end -- F171: counts that fell are uses (bags only, no combat log)
            if e == "PLAYER_ENTERING_WORLD" then
                local inst, kind = pc(_G.IsInInstance)
                if inst and (kind == "party" or kind == "raid") then pcall(B.SupplyNoteRun, B.SupplyState(), pc(_G.time)) end
                return
            end
            if e == "MAIL_SEND_SUCCESS" then return B.OnMailSent() elseif e == "MAIL_FAILED" then return B.OnMailFailed() end
            if e == "ITEM_LOCK_CHANGED" or e == "BAG_UPDATE_DELAYED" or e == "BANKFRAME_CLOSED" or e == "PLAYER_REGEN_DISABLED" then B.OnMoveEvent(e) end
            if e == "PLAYER_LOGOUT" then pcall(B.SnapMe, true); return end -- F148: the goals snapshot the Everyone view reads
            if e == "ITEM_LOCK_CHANGED" or e == "BANKFRAME_CLOSED" or e == "PLAYER_REGEN_DISABLED" then return end
            if e == "BAG_UPDATE_DELAYED" then B.Dirty("bags"); B.OnBagEvent()
            elseif e == "QUEST_LOG_UPDATE" or e == "SKILL_LINES_CHANGED" or e == "TRADE_SKILL_CLOSE" or e == "PLAYER_LEVEL_UP" or e == "TRAINER_UPDATE" then B.Dirty("ctx") end
            if e == "PLAYER_LOGIN" then
                B.RegisterTools(); B.HookDelete(); B.HookMail()
                if _G.hooksecurefunc and _G.ContainerFrame_Update and not B.tintHooked then
                    B.tintHooked = true
                    _G.hooksecurefunc("ContainerFrame_Update", (ns.Guard or function(_, fn) return fn end)("Butler.Tint", B.TintBags))
                end
            end
            if e == "PLAYER_LOGIN" or e == "ADDON_LOADED" then B.HookBaganator()
            elseif e == "TRAINER_SHOW" or e == "TRAINER_UPDATE" then B.ScanTrainer()
            elseif e == "OWNED_AUCTIONS_UPDATED" then onAuction() end
            if (e == "BAG_UPDATE_DELAYED" or e == "PLAYER_LOGIN") and not queued then
                queued = true -- one refresh a second at most (item data arriving for a whole bank: one redraw), never in combat
                local T = _G.C_Timer
                local function run()
                    queued = false
                    if pc(_G.InCombatLockdown) then return end
                    if B.baganator then pcall(B.RefreshMarks) end
                    if B.page and B.page:IsVisible() then B.page:Refresh() end
                end
                if T and T.After then T.After(1, run) else run() end
            end
        end))
    end)
end
-- an item's data arrived (Panels' bus, once per burst): its facts again, so the To-do shows its name and icon, not "item:id" and "?"
function B.OnItemLoaded(ids)
    for id in pairs(type(ids) == "table" and ids or {}) do B.Dirty("item", id) end
    if B.baganator then pcall(B.RefreshMarks) end
    if B.page and B.page:IsVisible() and not pc(_G.InCombatLockdown) then B.page:Refresh() end
end
if ns.Panels and ns.Panels.OnItemLoaded then ns.Panels.OnItemLoaded(B.OnItemLoaded) end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("john", L["John's"], function(pane) pg = B.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end
-- the passes that judge every stack read the chain once
for _, n in ipairs({ "ToDo", "Grid", "TintBags" }) do
    local fn = B[n]
    B[n] = function(...) return B.WithChain(fn, ...) end
end
return B
