-- TorporSim: planned moves between your characters (owner 2026-12-09). On John's Bags / Bank / Everyone grid you plan "send N of this
-- to <alt>" (right-click, or shift-click several and "Send selected to..."), or gold. The jobs live per account (TorporSimDB.transfers)
-- and show up on John's to-do of the character that holds the items: "Take out of the bank: N items" (a button at the bank, one
-- stack per click) and "Mail to <alt>: N items" (at the mailbox "Prepare mail" fills the send form: recipient, subject, up to 12
-- attachments, the gold; you press Send yourself: nothing is ever sent automatically). MAIL_SEND_SUCCESS ticks the job off once the
-- items have left the bags; the receiver sees "Incoming from <alt>" until they arrive. Soulbound and quest items are refused.
-- Pure rules tested in tests/transfer_test.lua; every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local X = {}
ns.Transfer = X

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, min, max = math.floor, math.min, math.max
X.PER_MAIL = 12      -- attachments per mail
X.POSTAGE = 30       -- copper per attached item (the classic value; Forever's own value is not in any source we hold)

---------------------------------------------------------------- rules (pure)
local function nameOf(chars, k) local e = type(chars) == "table" and chars[k]; return type(e) == "table" and e.name or tostring(k or "?"):match("^[^-]+") or "?" end
local function realmOf(k) return tostring(k or ""):match("%-(.+)$") end
-- alts that can receive mail from `from`: the same realm, the same faction (a character whose faction is not seen yet is offered)
function X.Destinations(chars, from)
    local me = type(chars) == "table" and chars[from] or {}
    local out = {}
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        if k ~= from and type(e) == "table" and (e.realm or realmOf(k)) == (me.realm or realmOf(from))
            and (not e.faction or not me.faction or e.faction == me.faction) then out[#out + 1] = { key = k, name = e.name or nameOf(chars, k) } end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end
-- f: item facts {bound, bind (0 none, 1 on pickup, 2 on equip, 3 on use, 4 quest)} -> true | false, why
function X.Mailable(f)
    f = f or {}
    if f.accountBound then return true end
    if f.bound or num(f.bind) == 1 then return false, L["Soulbound: it can't be mailed"] end
    if num(f.bind) == 4 or f.quest then return false, L["Quest items can't be mailed"] end
    return true
end
local function have(e, id)
    local n = 0
    for _, list in ipairs({ type(e) == "table" and e.bags or {}, type(e) == "table" and e.bank or {} }) do
        for _, x in ipairs(type(list) == "table" and list or {}) do if type(x) == "table" and num(x[1]) == id then n = n + (num(x[2]) or 1) end end
    end
    return n
end
local function newJob(jobs, o, chars)
    local j = { id = (jobs.n or #jobs) + 1, from = o.from, to = o.to, fromName = nameOf(chars, o.from), toName = nameOf(chars, o.to), state = "open", at = o.at }
    jobs.n = j.id
    jobs[#jobs + 1] = j
    return j
end
-- o = {item, qty, from, place ("bags" | "bank"), to, at}; f = the item's facts -> job | nil, why
function X.Plan(jobs, o, f, chars)
    local qty = floor(num(o.qty) or 0)
    if qty < 1 then return nil, L["Pick a quantity"] end
    if not o.to or o.to == o.from then return nil, L["Pick another character"] end
    local ok, why = X.Mailable(f)
    if not ok then return nil, why end
    local j = newJob(jobs, o, chars)
    j.item, j.qty, j.place, j.name, j.taken = num(o.item), qty, o.place == "bank" and "bank" or "bags", f and f.name, 0
    j.baseTo = have(type(chars) == "table" and chars[o.to], j.item)
    return j
end
-- "plan to sell" (owner 2026-12-09, Sell page): take it out of the bank on the next visit, list it at the AH. A job of kind "sell",
-- to = from (no mail). o = {item, qty, from, name, value (copper for the lot)}
function X.PlanSell(jobs, o)
    local qty = floor(num(o.qty) or 0)
    if qty < 1 or not num(o.item) then return nil end
    for _, j in ipairs(jobs) do if j.kind == "sell" and j.from == o.from and j.item == num(o.item) and j.state == "open" then return j end end
    local j = newJob(jobs, { from = o.from, to = o.from, at = o.at }, {})
    j.kind, j.item, j.qty, j.place, j.name, j.taken, j.value = "sell", num(o.item), qty, "bank", o.name, 0, num(o.value)
    return j
end
-- unplan (a second click) or done (listed / sold): the job goes. -> true when one went
function X.DropSell(jobs, me, id)
    for i = #jobs, 1, -1 do local j = jobs[i]; if j.kind == "sell" and j.from == me and j.item == id then table.remove(jobs, i); return true end end
    return false
end
-- {[item id] = job} of my open sell jobs
function X.SellJobs(jobs, me)
    local t = {}
    for _, j in ipairs(jobs or {}) do if j.kind == "sell" and j.from == me and j.state == "open" then t[j.item] = j end end
    return t
end
-- the bank prompt: {n = items still to take out, total = planned items, done = taken out, value}
function X.SellPrompt(jobs, me)
    local p = { n = 0, total = 0, done = 0, value = 0 }
    for _, j in pairs(X.SellJobs(jobs, me)) do
        p.total = p.total + 1
        if j.place == "bank" then p.n = p.n + 1; p.value = p.value + (j.value or 0) else p.done = p.done + 1 end
    end
    return p
end
-- o = {gold (copper), from, to}
function X.PlanGold(jobs, o, chars)
    local g = floor(num(o.gold) or 0)
    if g < 1 then return nil, L["Pick an amount"] end
    if not o.to or o.to == o.from then return nil, L["Pick another character"] end
    local j = newJob(jobs, o, chars)
    j.gold = g
    local e = type(chars) == "table" and chars[o.to]
    j.baseMoney = type(e) == "table" and num(e.money) or 0
    return j
end

local function plural(n, one, many) return string.format(n == 1 and L[one] or L[many], n) end
-- the to-do lines for character me: {kind = "bank" | "mail" | "incoming", text, to | from, n, gold}
function X.Lines(jobs, me, coin)
    local bank, mail, inc, order, iorder = 0, {}, {}, {}, {}
    for _, j in ipairs(jobs or {}) do
        if j.kind == "sell" then -- not mail: the sell line below
        elseif j.from == me and j.state == "open" then
            if j.item and j.place == "bank" then bank = bank + (j.qty - (j.taken or 0)) end
            local m = mail[j.to]
            if not m then m = { kind = "mail", to = j.to, name = j.toName, n = 0, gold = 0 }; mail[j.to] = m; order[#order + 1] = m end
            if j.item then m.n = m.n + j.qty else m.gold = m.gold + j.gold end
        elseif j.to == me and j.state == "sent" then
            local m = inc[j.from]
            if not m then m = { kind = "incoming", from = j.from, name = j.fromName, n = 0, gold = 0 }; inc[j.from] = m; iorder[#iorder + 1] = m end
            if j.item then m.n = m.n + j.qty else m.gold = m.gold + j.gold end
        end
    end
    local function what(m)
        local t = m.n > 0 and plural(m.n, "%d item", "%d items") or ""
        if m.gold > 0 then t = t .. (t ~= "" and (" " .. L["and"] .. " ") or "") .. coin(m.gold) end
        return t
    end
    local out = {}
    local sp = X.SellPrompt(jobs, me) -- planned to sell and still in the bank: first, so it is not forgotten
    if sp.n > 0 then out[#out + 1] = { kind = "sell", n = sp.n, gold = sp.value, text = string.format(L["Take out to sell: %s"], plural(sp.n, "%d item", "%d items")) .. (sp.value > 0 and (" (~" .. coin(sp.value) .. ")") or "") } end
    if bank > 0 then out[#out + 1] = { kind = "bank", n = bank, text = string.format(L["Take out of the bank: %s"], plural(bank, "%d item", "%d items")) } end
    for _, m in ipairs(order) do m.text = string.format(L["Mail to %s: %s"], m.name, what(m)); out[#out + 1] = m end
    for _, m in ipairs(iorder) do m.text = string.format(L["Incoming from %s: %s (check your mail)"], m.name, what(m)); out[#out + 1] = m end
    return out
end

-- F129: the one line under the mailbox ("mail") or bank ("bank") window -> text | nil
function X.DockLine(jobs, me, where, coin)
    local kind = where == "mail" and "mail" or where == "bank" and "bank" or nil
    if not kind then return nil end
    local first, n = nil, 0
    for _, l in ipairs(X.Lines(jobs, me, coin or tostring)) do
        if l.kind == kind then n = n + 1; first = first or l.text end
    end
    if not first then return nil end
    return n > 1 and (first .. " " .. string.format(L["(+%d more)"], n - 1)) or first
end

-- F130 cross-alt handoff banner: ONE line for character me. Mail sent to me and not arrived: "Mail from <alt> waiting: ...";
-- else mail I sent and the receiver has not got yet: "Next: log on to <alt> (...)". dismissed = the last dismissed sig: a dismissed banner
-- stays away until what it says changes. -> {kind, text, sig} | nil. Names, gold and mail stay on this machine (nothing here is sent).
function X.Handoff(jobs, me, chars, coin, dismissed)
    local function sum(pred, who)
        local n, g, names, seen, h, any = 0, 0, {}, {}, 5381, false
        for _, j in ipairs(jobs or {}) do
            if j.kind ~= "sell" and j.state == "sent" and pred(j) then
                any = true
                if j.item then n = n + (num(j.qty) or 0) else g = g + (num(j.gold) or 0) end
                local w = who(j)
                if not seen[w] then seen[w] = true; names[#names + 1] = w end
                for c in (tostring(j.id) .. ","):gmatch(".") do h = (h * 33 + c:byte()) % 4294967296 end -- djb2: a short sig, however many jobs
            end
        end
        if not any or (n == 0 and g == 0) then return nil end
        local t = n > 0 and plural(n, "%d item", "%d items") or ""
        if g > 0 then t = t .. (t ~= "" and (" " .. L["and"] .. " ") or "") .. coin(g) end
        local who = table.concat(names, ", ", 1, min(2, #names)) -- every counterpart is behind the total: two by name, the rest counted
        if #names > 2 then who = who .. " " .. string.format(L["+%d more"], #names - 2) end
        return t, who, string.format("%x", h)
    end
    local what, from, sig = sum(function(j) return j.to == me end, function(j) return j.fromName or nameOf(chars, j.from) end)
    local b
    if what then b = { kind = "incoming", text = string.format(L["Mail from %s waiting: %s"], from, what), sig = "i" .. sig }
    else
        what, from, sig = sum(function(j) return j.from == me end, function(j) return j.toName or nameOf(chars, j.to) end)
        if what then b = { kind = "next", text = string.format(L["Next: log on to %s (mail sent: %s)"], from, what), sig = "o" .. sig } end
    end
    if b and dismissed == b.sig then return nil end -- dismissed = the one sig the player dismissed last
    return b
end

-- whole stacks for qty: those that fit, biggest first, then the smallest stack left that covers the rest; or simply the biggest
-- stacks until qty is covered; whichever sends less (ponytail: two greedy tries, not the best subset)
local function pickStacks(list, qty)
    table.sort(list, function(a, b) return a.count > b.count end)
    local pick, left, took = {}, qty, {}
    for k, s in ipairs(list) do if s.count <= left then pick[#pick + 1] = s; left = left - s.count; took[k] = true end end
    if left > 0 then for k = #list, 1, -1 do if not took[k] and list[k].count >= left then pick[#pick + 1] = list[k]; left = 0; break end end end
    local big, got = {}, 0
    for _, s in ipairs(list) do if got < qty then big[#big + 1] = s; got = got + s.count end end
    local function total(t) local n = 0; for _, s in ipairs(t) do n = n + s.count end return n end
    if left > 0 or (got >= qty and total(big) < total(pick)) then pick = big end
    table.sort(pick, function(a, b) return a.count > b.count end)
    return pick
end
-- the mails to write on character me: open jobs whose items are in the bags (bank ones wait to be taken out) and gold.
-- stacks(id) -> {{bag, slot, count}} in the bags. A job takes whole stacks that add up to its quantity (ponytail: whole stacks,
-- so a job can send a little more than planned when no stacks add up; splitting stacks would need SplitContainerItem + cursor work).
-- -> {{to, toName, items = {{bag, slot, id, count, job}}, jobs = {job...}, subject, postage, money}}, 12 attachments a mail
function X.Mails(jobs, me, stacks)
    local by, order = {}, {}
    local used = {}
    for _, j in ipairs(jobs or {}) do
        if j.kind ~= "sell" and j.from == me and j.state == "open" and (j.gold or j.place == "bags") then
            local r = by[j.to]
            if not r then r = { to = j.to, toName = j.toName, items = {}, jobs = {}, money = 0 }; by[j.to] = r; order[#order + 1] = r end
            if j.gold then r.money = r.money + j.gold; r.jobs[#r.jobs + 1] = j
            else
                local list = {}
                for _, s in ipairs(stacks(j.item) or {}) do if not used[s.bag .. ":" .. s.slot] then list[#list + 1] = s end end
                local pick = pickStacks(list, j.qty)
                for _, s in ipairs(pick) do used[s.bag .. ":" .. s.slot] = true; r.items[#r.items + 1] = { bag = s.bag, slot = s.slot, id = j.item, count = s.count, job = j } end
                if #pick > 0 then r.jobs[#r.jobs + 1] = j end
            end
        end
    end
    local out = {}
    for _, r in ipairs(order) do
        local i, first = 1, true
        repeat
            local m = { to = r.toName, toKey = r.to, items = {}, jobs = {}, money = first and r.money or 0 }
            local seen = {}
            for k = i, min(#r.items, i + X.PER_MAIL - 1) do
                local it = r.items[k]
                m.items[#m.items + 1] = it
                if not seen[it.job] then seen[it.job] = true; m.jobs[#m.jobs + 1] = it.job end
            end
            if first then for _, j in ipairs(r.jobs) do if j.gold then m.jobs[#m.jobs + 1] = j end end end
            m.subject = string.format(L["TorporSim: %s"], #m.items > 0 and plural(#m.items, "%d item", "%d items") or L["gold"])
            m.postage = X.POSTAGE * #m.items
            if #m.items > 0 or m.money > 0 then out[#out + 1] = m end
            i, first = i + X.PER_MAIL, false
        until i > #r.items
    end
    return out
end

---------------------------------------------------------------- F056 smart alt-routing: rules -> letters (pure)
-- Rules, first match wins per bag slot: the item's Market group "mail" operation (Groups: Send to, Keep, Send at most), then the
-- built-in presets (each off until ticked): crafter (mats an alt's craft queue still needs: need - what that alt holds), boe (unbound
-- green+ gear: Butler's auction verdict -> the AH alt, other verdicts -> the disenchanter; never Keep / look / quest, never a gear-set
-- piece), recipes (one copy to an alt with that profession who does not know it), marked (items marked "mail" -> the bank alt).
-- slots {{bag, slot, id, count, bound, bind, quality, cls, name}}; ctx: me, chars, roles {bank, ah, disenchanter = char key}, on {preset
-- = true}, needs {[char key] = {[id] = n}}, verdict(slot), inSet(id), marked(id), groupRule(id) -> {to, keep, max, why},
-- recipeFor(slot) -> {prof, name}, profs {[char key] = {[prof] = true}}, knows(char key, prof, name).
-- -> letters {{to, toKey, items = {{bag, slot, id, count}}, why, subject, money = 0}}, 12 stacks a letter, one recipient each
X.PRESETS = { "crafter", "boe", "recipes", "marked" }
X.ROLES = { "bank", "ah", "disenchanter" }
X.WHY = { crafter = "crafter needs", boe_ah = "BoE to AH alt", boe_de = "BoE to disenchanter", recipes = "recipe to learn", marked = "marked mail" }
function X.FullName(chars, k)
    local e = type(chars) == "table" and chars[k]
    if type(e) ~= "table" then return tostring(k or "?") end
    return (e.name or nameOf(chars, k)) .. (e.surname and e.surname ~= "" and (" " .. e.surname) or "")
end
function X.Route(slots, ctx)
    ctx = ctx or {}
    local me, chars, on, roles = ctx.me, ctx.chars or {}, ctx.on or {}, ctx.roles or {}
    local used, out, by = {}, {}, {}
    local function key(s) return s.bag .. ":" .. s.slot end
    local function add(toKey, toName, s, why)
        if not toName or toKey == me or used[key(s)] then return end
        used[key(s)] = true
        local id = toKey or toName
        local r = by[id]
        if not r then r = { to = toName, toKey = toKey, list = {}, whys = {}, wseen = {} }; by[id] = r; out[#out + 1] = r end
        r.list[#r.list + 1] = { bag = s.bag, slot = s.slot, id = s.id, count = s.count, bank = s.bank }
        why = why or ""
        if not r.wseen[why] then r.wseen[why] = true; r.whys[#r.whys + 1] = why end
    end
    local function toAlt(k, s, why) if k and chars[k] then add(k, X.FullName(chars, k), s, why) end end
    local byId, order = {}, {}
    for _, s in ipairs(slots or {}) do
        if not s.locked and not s.bound and X.Mailable(s) then
            if not byId[s.id] then byId[s.id] = {}; order[#order + 1] = s.id end
            local l = byId[s.id]; l[#l + 1] = s
        end
    end
    local function free(list) local t = {}; for _, s in ipairs(list) do if not used[key(s)] then t[#t + 1] = s end end return t end
    for _, id in ipairs(order) do
        local list = byId[id]
        -- 1. the Market group's mail operation: keep N in whole stacks (the smallest stack that holds N, else the biggest ones until
        -- at least N are held; ponytail: not the best subset), send at most M
        local g = ctx.groupRule and ctx.groupRule(id)
        if g and g.to and g.to ~= "" then
            local st = free(list)
            -- F382 "Also from bank": the bank's stacks of this item join the pool (marked bank = true); Keep prefers a stack in the bags
            if g.fromBank and ctx.bankSlots then
                for _, s in ipairs(ctx.bankSlots(id) or {}) do
                    if not s.locked and not s.bound and X.Mailable(s) and not used[key(s)] then s.bank = true; st[#st + 1] = s end
                end
            end
            local keep, sent, cap, hold = num(g.keep) or 0, 0, num(g.max) or 0, {}
            table.sort(st, function(a, b) if a.count ~= b.count then return a.count < b.count end return not a.bank and b.bank and true or false end)
            for _, s in ipairs(st) do if keep > 0 and s.count >= keep then hold[s] = true; keep = 0 end end
            for i = #st, 1, -1 do if keep > 0 then hold[st[i]] = true; keep = keep - st[i].count end end
            for _, s in ipairs(st) do
                if cap <= 0 or sent + s.count <= cap then
                    if not hold[s] then
                        sent = sent + s.count
                        if chars[g.to] then toAlt(g.to, s, g.why) else add(nil, g.to, s, g.why) end
                    end
                end
                used[key(s)] = true -- first match wins: what the group keeps or caps stays, later rules never send it
            end
        end
        -- 2. crafter: the alt whose queue still needs the most of it, by the shortfall (need - that alt holds)
        if on.crafter then
            local best, short = nil, 0
            for k, need in pairs(ctx.needs or {}) do
                local n = k ~= me and chars[k] and ((num(need[id]) or 0) - have(chars[k], id)) or 0
                if n > short or (n == short and n > 0 and tostring(k) < tostring(best)) then best, short = k, n end
            end
            if best then for _, s in ipairs(pickStacks(free(list), short)) do toAlt(best, s, X.WHY.crafter) end end
        end
        for _, s in ipairs(free(list)) do
            -- 3. BoE flow
            if on.boe and num(s.bind) == 2 and (num(s.quality) or 0) >= 2 and (s.cls == 2 or s.cls == 4) and not (ctx.inSet and ctx.inSet(s.id)) then
                local v = ctx.verdict and ctx.verdict(s)
                if v == "auction" or v == "wait" then toAlt(roles.ah, s, X.WHY.boe_ah)
                elseif v ~= "keep" and v ~= "look" and v ~= "quest" then toAlt(roles.disenchanter, s, X.WHY.boe_de) end
            end
            -- 4. recipes: one copy each to the first alt (by name) with the profession who does not know it; skipped when I know it
            local rc = on.recipes and s.cls == 9 and ctx.recipeFor and ctx.recipeFor(s)
            if rc and not used[key(s)] and not (ctx.knows and ctx.knows(me, rc.prof, rc.name)) then
                local alts = {}
                for k, p in pairs(ctx.profs or {}) do
                    if k ~= me and chars[k] and type(p) == "table" and p[rc.prof] and not (ctx.knows and ctx.knows(k, rc.prof, rc.name)) then alts[#alts + 1] = k end
                end
                table.sort(alts)
                local gave = by.__recipes or {}; by.__recipes = gave
                for _, k in ipairs(alts) do
                    local gk = k .. "|" .. tostring(s.id)
                    if not gave[gk] then gave[gk] = true; toAlt(k, s, X.WHY.recipes); break end
                end
                -- a copy for every alt that lacks it went already: the rest stays
            end
            -- 5. marked "mail" -> the bank alt
            if on.marked and ctx.marked and ctx.marked(s.id) then toAlt(roles.bank, s, X.WHY.marked) end
        end
    end
    local letters = {}
    for _, r in ipairs(out) do
        for i = 1, #r.list, X.PER_MAIL do
            local l = { to = r.to, toKey = r.toKey, items = {}, money = 0, why = table.concat(r.whys, ", ") }
            for k = i, min(#r.list, i + X.PER_MAIL - 1) do l.items[#l.items + 1] = r.list[k] end
            l.subject = string.format(L["TorporSim: %s"], plural(#l.items, "%d item", "%d items"))
            letters[#letters + 1] = l
        end
    end
    return letters
end

-- MAIL_SEND_SUCCESS for mail m (m.before = {[id] = count in the bags when it was filled}): a job is sent when its item left the bags;
-- gold jobs ride along. -> jobs ticked
function X.TickSent(jobs, m, countNow)
    local n = 0
    for _, j in ipairs(m.jobs or {}) do
        if j.state == "open" and (j.gold or countNow(j.item) < ((m.before or {})[j.item] or math.huge)) then j.state = "sent"; n = n + 1 end
    end
    return n
end
-- on the receiver: a sent job is done once the item count (bags + bank) reached what it had at planning + qty, gold likewise. -> removed
function X.TickReceived(jobs, me, countNow, moneyNow)
    local n = 0
    for i = #jobs, 1, -1 do
        local j = jobs[i]
        if j.to == me and j.state == "sent" and ((j.item and countNow(j.item) >= (j.baseTo or 0) + j.qty) or (j.gold and (num(moneyNow) or 0) >= (j.baseMoney or 0) + j.gold)) then
            table.remove(jobs, i); n = n + 1
        end
    end
    return n
end
-- at the bank: the next bank slot to take out (bankStacks(id) -> {{bag, slot, count}}) -> {bag, slot, count, job} | nil
function X.BankNext(jobs, me, bankStacks)
    for _, j in ipairs(jobs or {}) do
        if j.from == me and j.state == "open" and j.item and j.place == "bank" then
            local s = (bankStacks(j.item) or {})[1]
            if s then return { bag = s.bag, slot = s.slot, count = s.count, job = j } end
        end
    end
end
function X.OnTaken(j, count) j.taken = (j.taken or 0) + (num(count) or 0); if j.taken >= j.qty then j.place = "bags" end end

---------------------------------------------------------------- withdraw for the craft queue (F358, bank-transfer 4.3)
-- needs {[id]=n}, bagCount(id) -> [{id, short}] sorted by id: what the queue still wants after what the bags hold
function X.CraftShortfall(needs, bagCount)
    local out = {}
    for id, n in pairs(type(needs) == "table" and needs or {}) do
        local short = (num(n) or 0) - (num(bagCount(id)) or 0)
        if short > 0 then out[#out + 1] = { id = id, short = short } end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end
-- the next single move out of the bank: bankStacks(id) -> {{bag, slot, count}}; hasRoom = a free bag slot to split into.
-- -> {id, bag, slot, count, split?} | nil, why ("no room to split")
function X.MatsMove(short, bankStacks, hasRoom)
    local room = type(hasRoom) == "function" and hasRoom or function() return hasRoom end
    local why
    for _, e in ipairs(short or {}) do
        local s = (bankStacks(e.id) or {})[1]
        if s then
            if s.count <= e.short then return { id = e.id, bag = s.bag, slot = s.slot, count = s.count } end
            if room(e.id) then return { id = e.id, bag = s.bag, slot = s.slot, count = e.short, split = e.short } end
            if s.count <= 2 * e.short then return { id = e.id, bag = s.bag, slot = s.slot, count = s.count } end
            why = "no room to split"
        end
    end
    return nil, why
end
local function bankHeld(e, id)
    local n = 0
    for _, x in ipairs(type(e) == "table" and type(e.bank) == "table" and e.bank or {}) do if type(x) == "table" and num(x[1]) == id then n = n + (num(x[2]) or 1) end end
    return n
end
-- what is still short once the bank has given what it can, with the other character holding the most of it in its bank
-- (alt cache only; the names stay on this machine) -> [{id, short, alt, altName, n}]
function X.StillShort(short, bankCount, chars, me)
    local out = {}
    for _, e in ipairs(short or {}) do
        local left = e.short - (num(bankCount(e.id)) or 0)
        if left > 0 then
            local r = { id = e.id, short = left }
            for k, c in pairs(type(chars) == "table" and chars or {}) do
                local n = k ~= me and bankHeld(c, e.id) or 0
                if n > (r.n or 0) or (n == r.n and n > 0 and tostring(k) < tostring(r.alt)) then r.alt, r.altName, r.n = k, nameOf(chars, k), n end
            end
            out[#out + 1] = r
        end
    end
    return out
end
X.MATS_WATCHDOG = 10
-- a run: started from a click; MatsStep is called on ITEM_LOCK_CHANGED / BAG_UPDATE_DELAYED and makes at most one move.
-- env = {needs, bagCount, bankStacks, hasRoom, isLocked, atBank, inCombat, visitNo, now, move}
function X.MatsStart(env) return { visit = env.visitNo(), at = env.now(), moves = 0, short = {} } end
function X.MatsStep(run, env)
    if run.done then return run.done end
    local function fin(r, why) run.done, run.why = r, why; return r end
    if not env.atBank() or env.visitNo() ~= run.visit then return fin("stop", "bank closed") end
    if env.inCombat() then return fin("stop", "combat") end
    if env.now() - run.at > X.MATS_WATCHDOG then return fin("stop", "no progress") end
    if env.isLocked() then return "wait" end
    run.short = X.CraftShortfall(env.needs(), env.bagCount)
    if #run.short == 0 then return fin("done") end
    run.n0 = math.max(run.n0 or 0, #run.short)
    local sig = {}
    for _, e in ipairs(run.short) do sig[#sig + 1] = e.id .. "=" .. e.short end
    sig = table.concat(sig, ",")
    if run.sig == sig then return fin("stop", "no progress") end -- the last move changed nothing
    if run.moves >= 2 * (run.n0 or #run.short) then return fin("stop", "no progress") end
    local m, why = X.MatsMove(run.short, env.bankStacks, env.hasRoom)
    if not m then return fin("done", why) end
    run.sig = sig
    env.move(m)
    run.moves, run.at = run.moves + 1, env.now()
    return "moved"
end

---------------------------------------------------------------- client
function X.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.transfers = type(d.transfers) == "table" and d.transfers or {}
    d.transfers.jobs = type(d.transfers.jobs) == "table" and d.transfers.jobs or {}
    return d.transfers.jobs
end
function X.Chars() return type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {} end
function X.Me() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local CC = function() return _G.C_Container or {} end
local function slots(bag) return num(pc(CC().GetContainerNumSlots or _G.GetContainerNumSlots, bag)) or 0 end
local function stacksIn(bags, id)
    local out = {}
    for _, b in ipairs(bags) do
        for s = 1, slots(b) do
            local d = pc(CC().GetContainerItemInfo, b, s)
            if type(d) == "table" and num(d.itemID) == id and not d.isLocked then out[#out + 1] = { bag = b, slot = s, count = num(d.stackCount) or 1 } end
        end
    end
    return out
end
local function bagList() return ns.BagIDs() end
local function bankList() return ns.BankBagIDs() end
local function bagCount(id) local n = 0; for _, s in ipairs(stacksIn(bagList(), id)) do n = n + s.count end return n end
X.atBank, X.atMail, X.mailIndex = false, false, 1

-- F130: the banner for character me (default: this one), its dismissal kept per character in TorporSimDB (local only)
local function dismissTable()
    X.DB()
    local d = _G.TorporSimDB.transfers
    d.dismiss = type(d.dismiss) == "table" and d.dismiss or {}
    return d.dismiss
end
local function dismissed(me) local v = dismissTable()[me]; return type(v) == "string" and v or nil end -- an older table shape is ignored
function X.HandoffNow(me, coin)
    me = me or X.Me()
    return X.Handoff(X.DB(), me, X.Chars(), coin or function(c) return string.format("%.0fg", (num(c) or 0) / 10000) end, dismissed(me))
end
function X.DismissHandoff(me, coin)
    me = me or X.Me()
    local b = X.HandoffNow(me, coin)
    if b then dismissTable()[me] = b.sig; return true end
    return false
end
-- John's tools (F300): booleans only, because John's results reach the server and alt names, gold and mail never may
function X.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or X.toolsDone then return end
    X.toolsDone = true
    TL.Register("transfer.handoff", { kind = "read", desc = "Is a cross-alt hand-off banner showing for this character (names and amounts stay local)",
        returns = "{ pending }", run = function() return { pending = X.HandoffNow() ~= nil } end })
    TL.Register("transfer.dismiss_handoff", { kind = "action", desc = "Dismiss this character's hand-off banner until its content changes",
        returns = "true | false", run = function() return X.DismissHandoff() end })
    TL.Register("transfer.show_handoff", { kind = "action", desc = "Show John's to-do, where the hand-off banner sits first",
        run = function() if ns.UI and ns.UI.Open then ns.UI.Open("john") end; return true end })
end

-- the button at the bank: one stack per click (a hardware click; UseContainerItem on a bank slot moves it to the bags)
function X.TakeOutNext()
    if not X.atBank or pc(_G.InCombatLockdown) then say(L["Open your bank first."]); return false end
    local nx = X.BankNext(X.DB(), X.Me(), function(id) return stacksIn(bankList(), id) end)
    if not nx then say(L["Nothing planned is left in the bank."]); return false end
    pc(CC().UseContainerItem or _G.UseContainerItem, nx.bag, nx.slot)
    X.OnTaken(nx.job, nx.count)
    return true
end
function X.PendingMails() return X.Mails(X.DB(), X.Me(), function(id) return stacksIn(bagList(), id) end) end
-- the send-mail form: m = { to, subject, items = {{ id, bag, slot }}, money (sent), cod (cash on delivery) } -> true when filled. Never
-- presses Send. Also the guild orders' "Prepare COD mail" (Orders.lua).
function X.FillMail(m)
    if pc(_G.InCombatLockdown) then say(L["Not in combat"]); return false end
    if _G.MailFrameTab_OnClick then pc(_G.MailFrameTab_OnClick, nil, 2) end -- the send tab
    local name, subj = _G.SendMailNameEditBox, _G.SendMailSubjectEditBox
    if not (name and _G.SendMailFrame) then say(L["TorporSim: open the mailbox send tab first"]); return false end
    pc(name.SetText, name, m.to)
    if subj then pc(subj.SetText, subj, m.subject) end
    m.before = {}
    for k, it in ipairs(m.items) do
        m.before[it.id] = m.before[it.id] or bagCount(it.id)
        pc(_G.ClearCursor)
        pc(CC().PickupContainerItem or _G.PickupContainerItem, it.bag, it.slot)
        pc(_G.ClickSendMailItemButton, k)
        pc(_G.ClearCursor)
    end
    local cod, money = num(m.cod) or 0, num(m.money) or 0
    -- the form's money box is the sent gold or the COD amount, by its two radio buttons (FrameXML reads them at Send)
    local cb, mb = _G.SendMailCODButton, _G.SendMailSendMoneyButton
    if cb and mb then pc(cb.SetChecked, cb, cod > 0); pc(mb.SetChecked, mb, cod <= 0) end
    if ns.MailSend and ns.MailSend.Fill then pc(ns.MailSend.Fill, m) end -- F309: TorporSim's Send tab sends with its own form
    -- always set, 0 too: an amount left in the box from an unsent COD mail must never go out as gold
    local amount = cod > 0 and cod or money
    if _G.MoneyInputFrame_SetCopper and _G.SendMailMoney then pc(_G.MoneyInputFrame_SetCopper, _G.SendMailMoney, amount)
    elseif cod > 0 then pc(_G.SetSendMailCOD, cod) else pc(_G.SetSendMailMoney, money) end
    return true
end
-- stacks of item id in the bags whose counts add up to exactly qty (largest first) -> {{ id, bag, slot, count }} | nil. ponytail: greedy,
-- may miss an exact fit a full search would find (5+2+2 for 4); then the player splits a stack
function X.StacksFor(id, qty)
    local st = stacksIn(bagList(), id)
    table.sort(st, function(a, b) return a.count > b.count end)
    local out, left = {}, qty
    for _, x in ipairs(st) do
        if left > 0 and x.count <= left and #out < X.PER_MAIL then out[#out + 1] = { id = id, bag = x.bag, slot = x.slot, count = x.count }; left = left - x.count end
    end
    return left == 0 and out or nil
end
-- the same for several { id, qty } specs at once (a materials barter mail): every spec must fit and all attachments must
-- fit in one mail -> {{ id, bag, slot, count }} | nil
function X.StacksForMany(specs)
    local out, n = {}, 0
    for _, s in ipairs(specs or {}) do
        local st = X.StacksFor(s.id, s.qty)
        if not st then return nil end
        for _, x in ipairs(st) do
            out[#out + 1] = x
            n = n + 1
            if n > X.PER_MAIL then return nil end
        end
    end
    return out
end
-- fill the send-mail form with mail number i (never presses Send)
function X.PrepareMail()
    if not X.atMail or pc(_G.InCombatLockdown) then say(L["Open a mailbox first."]); return false end
    local mails = X.PendingMails()
    local m = mails[1]
    if not m then say(L["Nothing to mail from this character."]); return false end
    if not X.FillMail(m) then return false end
    X.pending = m
    say(string.format(L["Mail to %s ready: postage %s. Press Send."], m.to, ns.Market and ns.Market.Coin and ns.Market.Coin(m.postage) or (m.postage .. "c")))
    return true
end
---------------------------------------------------------------- F362 mail-to-alt shortcuts (spec alts-views 4.6)
-- Right-click "Send to <alt>": the alts that need item `id` for a queued craft, a skill-up (could learn the recipe item) or its mail mark.
-- ctx = {me, chars, needs {[char key] = {[id] = n}}, learn(id) -> {char keys}, markTarget(id) -> char key | nil}; held = how many I have.
-- -> {{key, name, why = "craft,skillup,mark", qty}} craft first, then skill-up, then mark; never me, never hidden, never an alt that cannot
-- receive mail from me (other realm or faction); qty = the shortfall for a craft (at most what I hold), else all I hold
X.SHORTCUT_WHY = { craft = "crafter needs", skillup = "skill-up", mark = "marked mail" }
function X.Suggest(id, held, ctx)
    id, held = num(id), floor(num(held) or 0)
    ctx = ctx or {}
    if not id or held < 1 then return {} end
    local chars, ok = ctx.chars or {}, {}
    for _, d in ipairs(X.Destinations(chars, ctx.me)) do
        local e = chars[d.key]
        if not (type(e) == "table" and e.hidden) then ok[d.key] = X.FullName(chars, d.key) end
    end
    local by, order = {}, {}
    -- open and sent (not yet arrived) jobs for this item to an alt already count toward what it holds: a second click never double-sends
    local function pending(k)
        local n = 0
        for _, j in ipairs(type(ctx.jobs) == "table" and ctx.jobs or {}) do
            if type(j) == "table" and not j.kind and not j.gold and j.item == id and j.to == k and (j.state == "open" or j.state == "sent") then n = n + (num(j.qty) or 0) end
        end
        return n
    end
    local function add(k, why, qty)
        if not ok[k] then return end
        local r = by[k]
        if not r then r = { key = k, name = ok[k], whys = {}, qty = 0 }; by[k] = r; order[#order + 1] = r end
        r.whys[#r.whys + 1] = why
        if why == "craft" then r.craftQty = qty -- a craft shortfall is never widened to the whole stack by a skill-up or mark
        else r.otherQty = max(r.otherQty or 0, qty) end
    end
    local crafters = {}
    for k, need in pairs(type(ctx.needs) == "table" and ctx.needs or {}) do
        local short = ok[k] and ((type(need) == "table" and num(need[id]) or 0) - have(chars[k], id) - pending(k)) or 0
        if short > 0 then crafters[#crafters + 1] = { k = k, n = min(short, held) } end
    end
    table.sort(crafters, function(a, b) return a.k < b.k end)
    for _, c in ipairs(crafters) do add(c.k, "craft", c.n) end
    local lk = ctx.learn and ctx.learn(id) or {}
    local ls = {}
    for _, k in ipairs(type(lk) == "table" and lk or {}) do ls[#ls + 1] = k end
    table.sort(ls)
    for _, k in ipairs(ls) do add(k, "skillup", held) end
    local m = ctx.markTarget and ctx.markTarget(id)
    if m then add(m, "mark", held) end
    local rank = { craft = 1, skillup = 2, mark = 3 }
    for _, r in ipairs(order) do r.why = table.concat(r.whys, ","); r.rank = rank[r.whys[1]]; r.whys = nil; r.qty = r.craftQty or r.otherQty or 0; r.craftQty, r.otherQty = nil, nil end
    local seq = {}
    for i, r in ipairs(order) do seq[r] = i end
    table.sort(order, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return seq[a] < seq[b] end)
    for _, r in ipairs(order) do r.rank = nil end
    return order
end
-- one click on a suggestion: one Transfer job (from my bags); a second click on the same open job returns it ("Already planned")
function X.SendTo(jobs, o, f, chars)
    for _, j in ipairs(jobs) do
        if j.state == "open" and not j.kind and j.item == num(o.item) and j.from == o.from and j.to == o.to and j.place == "bags" then return j, L["Already planned"] end
    end
    return X.Plan(jobs, { item = o.item, qty = o.qty, from = o.from, place = "bags", to = o.to, at = o.at }, f, chars)
end
---------------------------------------------------------------- F056 client: the rules store, the bag scan, the letters to queue
-- one store per realm and faction (mail never crosses them): TorporSimDB.mailRules[realm-faction] = {roles = {bank, ah, disenchanter =
-- char key}, on = {crafter, boe, recipes, marked = true}}; Market group mail operations live in Groups.lua (Send to, Keep, Send at most)
function X.Rules()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.mailRules = type(d.mailRules) == "table" and d.mailRules or {}
    local rf = tostring(ns.RealmName and pc(ns.RealmName) or pc(_G.GetRealmName) or "?") .. "-" .. tostring(pc(_G.UnitFactionGroup, "player") or "?")
    local r = type(d.mailRules[rf]) == "table" and d.mailRules[rf] or {}
    d.mailRules[rf] = r
    r.roles = type(r.roles) == "table" and r.roles or {}
    r.on = type(r.on) == "table" and r.on or {}
    return r
end
-- the next alt for a role (a click on the role button cycles: none, then each mailable alt by name)
function X.CycleRole(role)
    local r, list = X.Rules(), X.Destinations(X.Chars(), X.Me())
    local cur, nxt = r.roles[role], nil
    for i, c in ipairs(list) do if c.key == cur then nxt = list[i + 1]; break end end
    if not cur then nxt = list[1] end
    r.roles[role] = nxt and nxt.key or nil
    return r.roles[role]
end

-- F358 client: "Get mats" at the bank. One move per ITEM_LOCK_CHANGED / BAG_UPDATE_DELAYED, the first from the click.
local itemInfo
X.visits = 0
local function anyLocked()
    for _, list in ipairs({ bagList(), bankList() }) do
        for _, b in ipairs(list) do
            for sl = 1, slots(b) do local d = pc(CC().GetContainerItemInfo, b, sl); if type(d) == "table" and d.isLocked then return true end end
        end
    end
    return false
end
-- generic bags only; the reagent bag (5) only for a reagent (a specialty bag refuses the split and strands the cursor)
local function freeSlot(id)
    local reagent = id and select(12, itemInfo(id)) == 7
    for _, b in ipairs(bagList()) do
        local fam = select(2, pc(CC().GetContainerNumFreeSlots or _G.GetContainerNumFreeSlots, b))
        local ok = (num(fam) or 0) == 0 and b ~= 5 or (b == 5 and reagent)
        if ok then
            for sl = 1, slots(b) do if not pc(CC().GetContainerItemInfo, b, sl) then return b, sl end end
        end
    end
end
function X.CurrentNeeds()
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    local by = {}
    for _, pd in pairs(type(data) == "table" and data.profs or {}) do for _, rec in ipairs(pd.recipes or {}) do if rec.s then by[rec.s] = rec end end end
    local cdb = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    return X.QueueNeeds(type(cdb.queue) == "table" and cdb.queue.items, function(sp) return by[sp] end)
end
local function realEnv()
    local needs = X.CurrentNeeds()
    return { needs = function() return needs end, bagCount = bagCount, bankStacks = function(id) return stacksIn(bankList(), id) end,
        hasRoom = function(id) return freeSlot(id) ~= nil end, isLocked = anyLocked,
        atBank = function() return X.atBank end, inCombat = function() return pc(_G.InCombatLockdown) and true or false end,
        visitNo = function() return X.visits end, now = function() return num(pc(_G.GetTime)) or 0 end,
        move = function(m)
            if m.split then
                local b, sl = freeSlot(m.id)
                if not b then return end
                pc(CC().SplitContainerItem or _G.SplitContainerItem, m.bag, m.slot, m.split)
                pc(CC().PickupContainerItem or _G.PickupContainerItem, b, sl)
                if pc(_G.CursorHasItem) then pc(_G.ClearCursor) end -- the pickup failed: put it back, never leave it on the cursor
            else pc(CC().UseContainerItem or _G.UseContainerItem, m.bag, m.slot) end
        end }
end
-- the lines under the button: "still short: 4x Iron Bar (Alt has 12 in bank)" (names stay local)
function X.StillShortLines()
    local env = (X.mats and not X.mats.done and X.matsEnv) or realEnv()
    local short = X.CraftShortfall(env.needs(), env.bagCount)
    local out = {}
    for _, r in ipairs(X.StillShort(short, function(id) local n = 0; for _, s in ipairs(env.bankStacks(id)) do n = n + s.count end return n end, X.Chars(), X.Me())) do
        local name = (itemInfo(r.id)) or ("item " .. r.id)
        out[#out + 1] = { id = r.id, alt = r.alt, text = r.altName and string.format(L["still short: %dx %s (%s has %d in bank)"], r.short, name, r.altName, r.n)
            or string.format(L["still short: %dx %s"], r.short, name) }
    end
    return out
end
function X.GetMats()
    if pc(_G.InCombatLockdown) then say(L["Can't do that in combat."]); return false end
    if not X.atBank then say(L["Open your bank first."]); return false end
    if X.mats and not X.mats.done then
        if (num(pc(_G.GetTime)) or 0) - X.mats.at <= X.MATS_WATCHDOG then return false end -- a second run waits for the first
        X.mats.done, X.mats.why = "stop", "no progress" -- a stale run is dropped
    end
    X.matsEnv = realEnv()
    X.mats = X.MatsStart(X.matsEnv)
    local run = X.mats
    local r = X.MatsStep(X.mats, X.matsEnv)
    local C = _G.C_Timer
    if r == "moved" and C and C.After then -- a move that fires no event must not leave the run open
        local function dog() if X.mats == run and not run.done then if X.matsEnv.now() - run.at > X.MATS_WATCHDOG then run.done, run.why = "stop", "no progress" else C.After(X.MATS_WATCHDOG, dog) end end end
        C.After(X.MATS_WATCHDOG + 0.5, dog)
    end
    if r == "done" and X.mats.moves == 0 then say(X.mats.why == "no room to split" and L["No room to split a stack in your bags."] or L["Your bags already hold the mats for the craft queue."]) end
    return r == "moved"
end
function X.MatsEvent()
    if X.mats and not X.mats.done then X.MatsStep(X.mats, X.matsEnv) end
end
local RECIPE_PROF = { [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering", [4] = "Blacksmithing", [5] = "Cooking", [6] = "Alchemy",
    [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing", [10] = "Jewelcrafting" }
itemInfo = function(id) local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo; return pc(f, id) end
-- this character's bag slots with the facts the rules read
function X.BagSlots()
    local out = {}
    for _, b in ipairs(bagList()) do
        for s = 1, slots(b) do
            local d = pc(CC().GetContainerItemInfo, b, s)
            local id = type(d) == "table" and num(d.itemID)
            if id then
                local name, _, q, _, _, _, _, _, _, _, _, cls, sub, bind = itemInfo(id)
                out[#out + 1] = { bag = b, slot = s, id = id, count = num(d.stackCount) or 1, locked = d.isLocked or nil, bound = d.isBound or nil,
                    quality = num(d.quality) or num(q), cls = num(cls), sub = num(sub), bind = num(bind), name = name, quest = num(cls) == 12 or nil }
            end
        end
    end
    return out
end
-- the craft queue's reagents (TorporSimCharDB.queue x the recipe data) -> {[id] = n}; mirrored per account at login and logout so the
-- character that holds the mats can see what this crafter still needs (Chars holds what it has)
function X.QueueNeeds(items, recOf)
    local out = {}
    for _, l in ipairs(type(items) == "table" and items or {}) do
        local rec = l.spellId and recOf(l.spellId)
        local r = type(rec) == "table" and rec.r or {}
        for i = 1, #r - 1, 2 do out[r[i]] = (out[r[i]] or 0) + (num(r[i + 1]) or 0) * (num(l.qty) or 0) end
    end
    return out
end
function X.MirrorNeeds()
    local cdb = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    local CB = ns.Crafts
    local data = CB and CB.Data and pc(CB.Data)
    local by = {}
    for _, pd in pairs(type(data) == "table" and data.profs or {}) do for _, rec in ipairs(pd.recipes or {}) do if rec.s then by[rec.s] = rec end end end
    X.DB()
    local t = _G.TorporSimDB.transfers
    t.needs = type(t.needs) == "table" and t.needs or {}
    local n = X.QueueNeeds(type(cdb.queue) == "table" and cdb.queue.items, function(s) return by[s] end)
    t.needs[X.Me()] = next(n) and n or nil
end
local function recipesOf(profs) local t = {}; for p, d in pairs(type(profs) == "table" and profs or {}) do if type(d) == "table" then t[p] = d end end return t end
-- the routing context from the saved data (pure X.Route reads only this)
function X.RouteCtx()
    local r, chars, me = X.Rules(), X.Chars(), X.Me()
    local adb, cdb = _G.TorporSimDB or {}, type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    local profs, recs = {}, {}
    for k, a in pairs(type(adb.craftAlts) == "table" and adb.craftAlts or {}) do
        if type(a) == "table" then recs[k] = recipesOf(a.profs); profs[k] = {}; for p in pairs(recs[k]) do profs[k][p] = true end end
    end
    recs[me] = recipesOf(cdb.professions)
    local function knows(k, prof, name)
        local p = recs[k] and recs[k][prof]
        for _, rc in ipairs(type(p) == "table" and type(p.recipes) == "table" and p.recipes or {}) do
            if type(rc) == "table" and type(rc.name) == "string" and rc.name:lower() == name:lower() then return true end
        end
        return false
    end
    -- a group's "Send to" is typed: my character by full or first name, else the name as typed
    local function keyOf(name)
        for k in pairs(chars) do if X.FullName(chars, k) == name or nameOf(chars, k) == name or k == name then return k end end
        return name
    end
    local B, G, GS = ns.Butler, ns.Groups, ns.GearSets
    local bctx = B and B.Context and pc(B.Context)
    local am = type(adb.marks) == "table" and type(adb.marks.items) == "table" and adb.marks.items or {}
    local cm = type(cdb.marks) == "table" and cdb.marks or {}
    return { me = me, chars = chars, roles = r.roles, on = r.on, needs = type(adb.transfers) == "table" and adb.transfers.needs or {},
        verdict = function(s) return bctx and B.Categorize and pc(B.Categorize, pc(B.Facts, s.id, bctx, { bound = s.bound })) end,
        inSet = function(id) return GS and GS.SetOf and pc(GS.SetOf, id) ~= nil or false end,
        marked = function(id) return (cm[id] or am[id]) == "mail" end,
        groupRule = function(id)
            local o, name
            if G and G.ItemOp then o, name = pc(G.ItemOp, id, "mail") end -- "a and f()" keeps one value: the group name was lost
            if type(o) == "table" and type(o.target) == "string" and o.target ~= "" then return { to = keyOf(o.target), keep = o.keep, max = o.max, why = name, fromBank = o.fromBank and true or nil } end
        end,
        -- F382: this character's bank as of its last bank visit (Chars snapshot {{id, count}}); the stacks cannot be attached from a mailbox
        bankSlots = function(id)
            local out, e = {}, chars[me]
            for i, x in ipairs(type(e) == "table" and type(e.bank) == "table" and e.bank or {}) do
                if type(x) == "table" and num(x[1]) == id then
                    local _, _, q, _, _, _, _, _, _, _, _, cls, sub, bind = itemInfo(id)
                    out[#out + 1] = { bag = "bank", slot = i, id = id, count = num(x[2]) or 1, bind = num(bind), cls = num(cls), sub = num(sub), quality = num(q), quest = num(cls) == 12 or nil, bank = true }
                end
            end
            return out
        end,
        recipeFor = function(s)
            local prof = s.cls == 9 and RECIPE_PROF[s.sub or -1]
            if prof and s.name then return { prof = prof, name = (s.name:gsub("^[^:]+:%s*", "")) } end
        end,
        profs = profs, knows = knows }
end
-- the live context for X.Suggest, read from the saved data (alt-store fields stay on this client)
function X.SuggestCtx()
    local rc = X.RouteCtx()
    local d = _G.TorporSimDB or {}
    local hidden = type(d.settings) == "table" and type(d.settings.hiddenAlts) == "table" and d.settings.hiddenAlts or {}
    local chars = {}
    for k, e in pairs(rc.chars) do if not hidden[k] then chars[k] = e end end
    return { me = rc.me, chars = chars, needs = rc.needs, jobs = X.DB(),
        learn = function(id)
            local out, CB = {}, ns.Crafts
            local w = CB and CB.WhoCanCraft and pc(CB.WhoCanCraft, id)
            for _, r in ipairs(type(w) == "table" and w.learn or {}) do if r.ready and r.key then out[#out + 1] = r.key end end
            return out
        end,
        markTarget = function(id) if rc.marked(id) then return rc.roles.bank end end }
end
-- the item's facts from the live bag slots (bound only when every stack is bound; quest by class) with the item-info bind type
function X.Facts(id)
    local name, _, q, _, _, _, _, _, _, _, _, cls, _, bind = itemInfo(id)
    local f = { name = name, bind = num(bind), quality = num(q), quest = num(cls) == 12 or nil }
    local any, allBound = false, true
    for _, sl in ipairs(X.BagSlots()) do
        if sl.id == id then any = true; if not sl.bound then allBound = false end; if sl.quest then f.quest = true end end
    end
    f.bound = (any and allBound) or nil
    return f
end
-- -> the suggestions for item id from what my bags hold now; none for a soulbound or quest item
function X.SuggestFor(id)
    if not X.Mailable(X.Facts(id)) then return {} end
    return X.Suggest(id, X.BagCount(id), X.SuggestCtx())
end
-- plan the pick-th suggestion -> job | nil, why
function X.PlanShortcut(id, pick)
    local list = X.SuggestFor(id)
    local s = list[floor(num(pick) or 1)]
    if not s then return nil, L["No such shortcut"] end
    local f = X.Facts(id)
    local ok, why = X.Mailable(f)
    if not ok then return nil, why end
    return X.SendTo(X.DB(), { item = id, qty = s.qty, from = X.Me(), to = s.key, at = pc(_G.time) }, X.Facts(id), X.Chars())
end
-- every letter to queue on this character: the Transfer jobs first ("Transfer"), then the rules' letters from what is left.
-- -> {{to, toKey, items = {{id, count}}, money, why, subject, jobs = {job ids}}}
function X.QueueLetters()
    local chars, out, taken = X.Chars(), {}, {}
    local bank = { stacks = 0, count = 0 } -- F382: stacks the rules would send that still sit in the bank (counts only)
    for _, m in ipairs(X.PendingMails()) do
        local l = { to = m.toKey and X.FullName(chars, m.toKey) or m.to, toKey = m.toKey, items = {}, money = m.money or 0, why = L["Transfer"], subject = m.subject, jobs = {} }
        for _, it in ipairs(m.items) do l.items[#l.items + 1] = { id = it.id, count = it.count }; taken[it.bag .. ":" .. it.slot] = true end
        for _, j in ipairs(m.jobs) do l.jobs[#l.jobs + 1] = j.id end
        out[#out + 1] = l
    end
    local left = {}
    for _, s in ipairs(X.BagSlots()) do if not taken[s.bag .. ":" .. s.slot] then left[#left + 1] = s end end
    for _, l in ipairs(X.Route(left, X.RouteCtx())) do
        local items = {}
        for _, it in ipairs(l.items) do
            if it.bank then bank.stacks, bank.count = bank.stacks + 1, bank.count + (num(it.count) or 0) -- a letter takes bag stacks only
            else items[#items + 1] = { id = it.id, count = it.count } end
        end
        l.items = items
        if #items > 0 then
            l.subject = string.format(L["TorporSim: %s"], plural(#items, "%d item", "%d items"))
            out[#out + 1] = l
        end
    end
    return out, bank
end
-- MAIL_SEND_SUCCESS of a queued letter: its Transfer jobs (by id) are sent once their items left the bags (bags update a moment later)
function X.TickLetter(l, before)
    local byId, m = {}, { jobs = {}, before = before }
    for _, j in ipairs(X.DB()) do byId[j.id] = j end
    for _, id in ipairs(type(l.jobs) == "table" and l.jobs or {}) do if byId[id] then m.jobs[#m.jobs + 1] = byId[id] end end
    if #m.jobs == 0 then return 0 end
    return X.TickSent(X.DB(), m, bagCount)
end
X.BagCount = bagCount

function X.MailButtonText()
    local n = #X.PendingMails()
    if n > 1 then return string.format(L["Next mail (%d left)"], n) end
    return L["Prepare mail"]
end

-- F129: one micro-dock strip under a window (mailbox, bank, flight map, innkeeper). It sits below `anchor`, never hides or replaces it,
-- and is hidden again with text == nil. One frame is reused for every window (no sprawl).
local dock, texts, owner = nil, setmetatable({}, { __mode = "k" }), nil
local function paintDock()
    if not owner then if dock then pcall(dock.Hide, dock) end return end
    local Th = ns.Theme
    if not dock and Th and _G.CreateFrame and _G.UIParent then
        dock = Th.Panel(_G.UIParent, Th.C.bg, Th.C.gold)
        dock:SetHeight(22); dock:SetFrameStrata("HIGH")
        dock.text = Th.Text(dock, "", Th.C.white); dock.text:SetPoint("LEFT", 8, 0); dock.text:SetPoint("RIGHT", -8, 0)
    end
    if not dock then return end
    pcall(function()
        dock:ClearAllPoints(); dock:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2); dock:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -2)
        dock.text:SetText(texts[owner]); dock:Show()
    end)
end
-- text per anchor: the newest window owns the strip; text == nil drops that anchor's line, and the strip hides only when the owner
-- closed (another window still open takes it over)
function X.Dock(anchor, text)
    if not anchor then return end
    if text then texts[anchor] = text; owner = anchor
    else
        texts[anchor] = nil
        if owner == anchor then owner = next(texts) end
    end
    paintDock()
end
function X.DockState() return owner, owner and texts[owner] or nil, owner ~= nil end
function X.DockCoin(c) return ns.Market and ns.Market.Coin and ns.Market.Coin(c) or (tostring(c) .. "c") end
local function dockFor(where, anchor) X.Dock(anchor, X.DockLine(X.DB(), X.Me(), where, X.DockCoin)) end
local function dockRefresh() -- the text goes stale after a send or a take-out: repaint every window that is open
    if X.atMail then dockFor("mail", _G.MailFrame) end
    if X.atBank then dockFor("bank", _G.BankFrame) end
end

local function onEvent(_, e)
    if e == "PLAYER_LOGOUT" then pcall(X.MirrorNeeds); return end
    if e == "PLAYER_LOGIN" then
        pcall(X.RegisterTools)
        local c = X.Chars()[X.Me()]
        if type(c) == "table" then c.faction = pc(_G.UnitFactionGroup, "player") or c.faction end
        pcall(X.MirrorNeeds)
    elseif e == "BANKFRAME_OPENED" then X.atBank, X.visits = true, X.visits + 1; dockFor("bank", _G.BankFrame)
    elseif e == "BANKFRAME_CLOSED" then X.atBank = false; X.Dock(_G.BankFrame, nil)
    elseif e == "MAIL_SHOW" then X.atMail = true; dockFor("mail", _G.MailFrame)
    elseif e == "MAIL_CLOSED" then X.atMail, X.pending = false, nil; X.Dock(_G.MailFrame, nil)
    elseif e == "MAIL_SEND_SUCCESS" and X.pending then
        local m = X.pending
        X.pending = nil
        local C = _G.C_Timer -- the bags update just after the event
        local function tick() X.TickSent(X.DB(), m, bagCount); dockRefresh() end
        if C and C.After then C.After(0.5, tick) else tick() end
    end
    if e == "BAG_UPDATE_DELAYED" or e == "ITEM_LOCK_CHANGED" or e == "BANKFRAME_CLOSED" then pcall(X.MatsEvent) end
    if e == "BAG_UPDATE_DELAYED" or e == "PLAYER_MONEY" or e == "PLAYER_LOGIN" then
        X.TickReceived(X.DB(), X.Me(), function(id) return num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, true)) or 0 end, pc(_G.GetMoney))
        dockRefresh()
    end
    local B = ns.Butler
    if B and B.page and pc(B.page.IsVisible, B.page) then B.page:Refresh() end
end
local guarded = (ns.Guard or function(_, fn) return fn end)("Transfer.OnEvent", onEvent)
X.OnEvent = guarded
if _G.CreateFrame then
    pcall(function()
        local fr = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LOGOUT", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "ITEM_LOCK_CHANGED" }) do pcall(fr.RegisterEvent, fr, e) end
        fr:SetScript("OnEvent", guarded)
    end)
end
return X
