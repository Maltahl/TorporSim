-- TorporSim: the mailbox inbox engine (F363, merged F366). Spec wow-forever-cleanroom/specs/mail-inbox.md (+ mail-window.md,
-- mail-forever-api.md). "Inbox" in code means John's answer addons, so this is ns.Mailbox; "Inbox" is only the tab label.
-- One letter reader (B.Read / B.Letters, every client call under pcall) and one kind classifier (B.Kind), shared with Ledger.lua,
-- PriceHistory.lua and AuctionTools.lua. Collect runs start from a click (Collect / a kind row / Take all / a John prepared
-- button) and then step on a timer: one server request per step, only while C_Mail.IsCommandPending() is false and the pace
-- (Settings mailPace, 0.15 s) has passed; every step re-reads the inbox and finds its letter again by key (an emptied letter is
-- deleted and the rest move up). Never COD, never GM, never held stranger gold (F366: banner + Return / Trust / Take anyway, two
-- clicks each; local log TorporSimDB.mail.log, never synced). The 50-letter cap: C_Mail.CanCheckInbox countdown, one CheckInbox per
-- allowed window, resume on MAIL_INBOX_UPDATE, give up after two refreshes that bring nothing. The one writer of the inbox snapshot
-- (alt store chars[k].mailIn + loc.mail through Alts.ScanMail; F055 reads expiry from it). Return / Delete: two clicks; select mode
-- runs Take / Return / Delete over the ticked letters with one confirm. Hosted on the mail window's Inbox tab (MailView.lua F309)
-- and on Blizzard's InboxFrame when the game's mailbox is used.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = { visit = 0, open = false, sel = {}, selectMode = false, status = "", heldSeen = {} }
ns.Mailbox = B
B.ARM_SEC, B.LOG_MAX, B.MAX_CHECKS, B.UPDATE_WAIT = 5, 300, 2, 10
B.GROUPS = { { "all", "All" }, { "ah_sold", "Auction: sold" }, { "ah_won", "Auction: won" }, { "ah_back", "Cancelled + expired" },
    { "ah_outbid", "Auction: outbid refunds" }, { "gold", "Gold only" }, { "items", "Items only" }, { "own", "From my characters" },
    { "system", "System" }, { "players", "From players" } }

local NS = ns.NoSecret or function(v) return v end
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function secret(v) return _G.issecretvalue and _G.issecretvalue(v) and true or false end
local function gametime() return num(pc(_G.GetTime)) or os.clock() end
local band = (bit and bit.band) or (bit32 and bit32.band) or function() return 0 end
local function opt(k, d) local S = ns.Settings; local v = S and S.Get and S.Get(k); if v == nil then return d end return v end
function B.Pace() return math.max(0.1, math.min(1, num(opt("mailPace", 0.15)) or 0.15)) end
function B.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.mail = type(d.mail) == "table" and d.mail or {}
    d.mail.trust = type(d.mail.trust) == "table" and d.mail.trust or {}
    d.mail.log = type(d.mail.log) == "table" and d.mail.log or {}
    return d.mail
end
local function gold(c) return string.format("%.0fg", math.floor((num(c) or 0) / 10000)) end

---------------------------------------------------------------- names: own characters, friends, guild, trusted
local function low(s) return type(s) == "string" and s:lower() or "" end
local function bare(s) return low(s):gsub("%-[^%-%s]*$", "") end -- "First Surname-Realm" -> "first surname"
-- the sender format on Forever is unprobed (P7: "First", "First Surname", "First-Surname"): match on all three
local function same(a, b)
    if ns.SameName and ns.SameName(a, b) then return true end
    a, b = bare(a), bare(b)
    if a == "" or b == "" then return false end
    if a == b or a:gsub("%-", " ") == b or b:gsub("%-", " ") == a then return true end
    local fa, fb = a:match("^%S+"), b:match("^%S+")
    return fa == fb and (fa == a or fb == b)
end
function B.IsOwn(sender)
    if type(sender) ~= "string" or sender == "" then return false end
    local G = ns.Ledger
    if G and G.IsOwn and pc(G.IsOwn, sender) then return true end
    local chars = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}
    for k, e in pairs(chars) do
        local n = type(e) == "table" and e.name and (e.surname and (e.name .. " " .. e.surname) or e.name) or tostring(k):match("^(.-)%-[^%-]*$")
        if n and same(sender, n) then return true end
    end
    return false
end
-- friends list + guild roster + the trust list, read once per pass (known(sender) -> true)
local function knownSet()
    local names = {}
    local F = _G.C_FriendList
    for i = 1, (F and num(pc(F.GetNumFriends))) or 0 do
        local f = pc(F.GetFriendInfoByIndex, i)
        if type(f) == "table" and type(f.name) == "string" then names[#names + 1] = f.name end
    end
    for i = 1, math.min(num(pc(_G.GetNumGuildMembers)) or 0, 1000) do
        local n = pc(_G.GetGuildRosterInfo, i)
        if type(n) == "string" then names[#names + 1] = n end
    end
    local trust = B.DB().trust
    return function(s)
        if trust[low(s)] or trust[bare(s)] then return true end
        for _, n in ipairs(names) do if same(s, n) then return true end end
        return false
    end
end

---------------------------------------------------------------- one letter reader + the kind classifier
local pats = {}
-- a localised subject format -> an anchored pattern (%s / %d captured); built once per format
function B.Pat(fmt, fallback)
    fmt = type(fmt) == "string" and fmt or fallback
    if not pats[fmt] then
        pats[fmt] = "^" .. fmt:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)") .. "$"
    end
    return pats[fmt]
end
local SUBJ = { { "ah_sold", "AUCTION_SOLD_MAIL_SUBJECT", "Auction successful: %s" }, { "ah_expired", "AUCTION_EXPIRED_MAIL_SUBJECT", "Auction expired: %s" },
    { "ah_cancelled", "AUCTION_REMOVED_MAIL_SUBJECT", "Auction cancelled: %s" }, { "ah_outbid", "AUCTION_OUTBID_MAIL_SUBJECT", "Outbid on %s" } }
local function subjectKind(subject)
    for _, s in ipairs(SUBJ) do
        local name = subject:match(B.Pat(_G[s[2]], s[3]))
        if name then return s[1], name end
    end
end
-- m (a B.Read letter) -> kind, item name from an AH subject. First match wins (spec 2).
function B.Kind(m)
    if m.cod > 0 then return "cod" end
    if m.gm then return "gm" end
    local sk, name = subjectKind(m.subject)
    if m.invoice == "seller" or sk == "ah_sold" then return "ah_sold", name end
    if m.invoice == "buyer" then return "ah_won", name end
    if sk then return sk, name end
    if m.canReply == false then return "system" end
    if m.returned then return "returned" end
    if B.IsOwn(m.sender) then return "own" end
    if m.items > 0 then return "player_items" end
    return m.money > 0 and "player_gold" or "player_letter"
end
B.PLAYER = { player_gold = true, player_items = true, player_letter = true }

-- letter i -> { i, sender, subject, money, hidden, cod, days, items, read, returned, canReply, gm, textCreated, invoice, att, kind, item,
-- base } or nil when the index is gone. Secret money is "hidden": money 0 here, never taken by us. A secret COD is still a COD (cod 1).
function B.Read(i)
    local ok, _, _, sender, subject, money, cod, days, items, read, returned, textCreated, canReply, gm = pcall(_G.GetInboxHeaderInfo, i)
    if not ok or (sender == nil and subject == nil and days == nil) then return nil end
    local hidden = secret(money) or secret(cod)
    sender, subject = NS(sender), NS(subject)
    local m = { i = i, sender = type(sender) == "string" and sender or "?", subject = type(subject) == "string" and subject or "",
        money = hidden and 0 or num(money) or 0, hidden = hidden, cod = secret(cod) and 1 or num(cod) or 0, days = num(days) or 0,
        read = read and true or false, returned = returned and true or false, textCreated = textCreated and true or false,
        canReply = canReply ~= false, gm = gm and true or false, att = {} }
    m.invoice, m.invItem = pc(_G.GetInboxInvoiceInfo, i)
    for a = 1, (items == nil or num(items) == 0) and 0 or num(_G.ATTACHMENTS_MAX_RECEIVE) or 16 do -- header says none: no 16-slot probe
        local _, id, tex, count = pc(_G.GetInboxItem, i, a)
        id = num(id)
        if not id then id = num(tostring(pc(_G.GetInboxItemLink, i, a) or ""):match("item:(%d+)")) end
        if id then m.att[#m.att + 1] = { slot = a, id = id, count = math.max(1, num(count) or 1), tex = tex } end
    end
    m.items = math.max(#m.att, num(items) or 0)
    m.kind, m.item = B.Kind(m)
    if m.invoice and not m.item and type(m.invItem) == "string" then m.item = m.invItem end
    m.base = m.sender .. "|" .. m.subject .. "|" .. m.money .. "|" .. m.cod .. "|" .. math.floor(m.days * 24 + 0.5)
    return m
end
function B.KindOf(i) local m = B.Read(i); return m and m.kind end

local function holdRule(m, known)
    return opt("mailHold", true) and m.money > 0 and (m.kind == "player_gold" or m.kind == "player_items") and not known(m.sender)
end
-- every shown letter, keyed (a repeat key gets "#2", "#3") and marked held (F366)
function B.Letters()
    local out, seen, known = {}, {}, nil
    for i = 1, math.min(num((pc(_G.GetInboxNumItems))) or 0, 100) do
        local m = B.Read(i)
        if m then
            seen[m.base] = (seen[m.base] or 0) + 1
            m.key = seen[m.base] > 1 and (m.base .. "#" .. seen[m.base]) or m.base
            if m.money > 0 and (m.kind == "player_gold" or m.kind == "player_items") then known = known or knownSet() end
            m.held = known and holdRule(m, known) or false
            out[#out + 1] = m
        end
    end
    return out
end
function B.Find(key, letters) for _, m in ipairs(letters or B.Letters()) do if m.key == key then return m end end end
function B.HeldCount() local n = 0; for _, m in ipairs(B.Letters()) do if m.held then n = n + 1 end end return n end
function B.Shown() local s, t = pc(_G.GetInboxNumItems); s = num(s) or 0; return s, math.max(s, num(t) or 0) end

---------------------------------------------------------------- groups (the Collect menu) and what a run may take
function B.InGroup(m, g)
    local k = m.kind
    if g == "all" then return not (opt("mailKeepPlayer", true) and B.PLAYER[k]) end
    if g == "ah_back" then return k == "ah_expired" or k == "ah_cancelled" end
    if g == "gold" then return m.money > 0 end
    if g == "items" then return m.items > 0 end
    if g == "players" then return k == "player_gold" or k == "player_items" end
    return k == g
end
-- run = { group, keys = {key = true} (one letter / the selection), allowHeld } -> true when this letter may be emptied
function B.Collectable(m, run)
    if m.kind == "cod" or m.kind == "gm" or (m.money <= 0 and m.items <= 0) then return false end
    if m.held and not run.allowHeld then return false end
    if run.keys then return run.keys[m.key] and true or false end
    return B.InGroup(m, run.group or "all")
end
function B.Counts(letters)
    letters = letters or B.Letters()
    local c = { held = 0, letters = #letters }
    for _, g in ipairs(B.GROUPS) do c[g[1]] = 0 end
    for _, m in ipairs(letters) do
        if m.held then c.held = c.held + 1 end
        for _, g in ipairs(B.GROUPS) do if B.Collectable(m, { group = g[1] }) then c[g[1]] = c[g[1]] + 1 end end
    end
    local s, t = B.Shown()
    c.waiting = t - s
    return c
end

---------------------------------------------------------------- bag room, per item (spec 4)
local REAGENT_BAG = 5
local function isReagent(id) local r = { pc(_G.C_Item and _G.C_Item.GetItemInfoInstant, id) }; return num(r[6]) == 7 end -- ponytail: Tradeskill class = reagent (probe)
local function maxStack(id)
    local I = _G.C_Item
    return num(I and pc(I.GetItemMaxStackSizeByID, id)) or num(select(8, pc(_G.GetItemInfo, id))) or 1
end
-- the bags now: { bags = { [b] = { free, family } }, stacks = { [id] = { room, ... } } }
function B.Room()
    local CC, r = _G.C_Container, { bags = {}, stacks = {} }
    for b = 0, REAGENT_BAG do
        local n = num(pc(CC and CC.GetContainerNumSlots, b)) or 0
        if n > 0 then
            local free, fam = pc(CC.GetContainerNumFreeSlots, b)
            r.bags[b] = { free = num(free) or 0, family = num(fam) or 0 }
            for s = 1, n do
                local it = pc(CC.GetContainerItemInfo, b, s)
                local id = type(it) == "table" and num(it.itemID)
                if id then
                    local room = maxStack(id) - (num(it.stackCount) or 1)
                    if room > 0 then r.stacks[id] = r.stacks[id] or {}; table.insert(r.stacks[id], room) end
                end
            end
        end
    end
    return r
end
-- does count of id fit? Uses the room up when it does, so a plan of several takes stays honest.
function B.Fits(room, id, count)
    for k, left in ipairs(room.stacks[id] or {}) do
        if left >= count then room.stacks[id][k] = left - count; return true end
    end
    local fam = num(pc(_G.C_Item and _G.C_Item.GetItemFamily, id)) or 0
    for b = 0, REAGENT_BAG do
        local x = room.bags[b]
        local ok = x and x.free > 0 and (b == REAGENT_BAG and isReagent(id) or b ~= REAGENT_BAG and (x.family == 0 or band(x.family, fam) ~= 0))
        if ok then
            x.free = x.free - 1
            local left = maxStack(id) - count
            if left > 0 then room.stacks[id] = room.stacks[id] or {}; table.insert(room.stacks[id], left) end
            return true
        end
    end
    return false
end
local function allFit(m, room, skip)
    for _, a in ipairs(m.att) do if skip[a.id] or not B.Fits(room, a.id, a.count) then return false end end
    return true
end

---------------------------------------------------------------- the local log (never synced) and two-click arming
function B.Log(kind, m)
    local log = B.DB().log
    log[#log + 1] = { t = num(pc(_G.time)) or 0, char = ns.CharKey and pc(ns.CharKey) or pc(_G.UnitName, "player"), kind = kind,
        sender = m.sender, money = m.money, subject = m.subject }
    while #log > B.LOG_MAX do table.remove(log, 1) end
end
function B.LogText()
    local out = {}
    for _, e in ipairs(B.DB().log) do
        out[#out + 1] = string.format("%s  %s  %s  %s  %s  %s", pc(_G.date, "%Y-%m-%d %H:%M", e.t) or tostring(e.t), tostring(e.char or "?"),
            tostring(e.kind), tostring(e.sender), gold(e.money), tostring(e.subject or ""))
    end
    return table.concat(out, "\n")
end
-- the first click arms id, a second within ARM_SEC confirms -> true
function B.Arm(id)
    local t = gametime()
    if B.arm and B.arm.id == id and t - B.arm.t <= B.ARM_SEC then B.arm = nil; return true end
    B.arm = { id = id, t = t }
    if B.Paint then pc(B.Paint) end
    return false
end
function B.Armed(id) return B.arm and B.arm.id == id and gametime() - B.arm.t <= B.ARM_SEC or false end

---------------------------------------------------------------- runs
local function say(s) if B.status ~= s then B.status = s; if B.Paint then pc(B.Paint) end end end
local function begin(r)
    r.visit, r.at, r.n, r.goldIn, r.itemsIn, r.checks, r.skip = B.visit, -math.huge, 0, 0, 0, 0, {}
    r.op = r.op or "take"
    local n = 0
    for _, m in ipairs(B.Letters()) do if r.op ~= "take" or B.Collectable(m, r) then n = n + 1 end end
    r.total = n
    B.run = r
    say(L["Collecting..."])
    if B.driver then B.driver:Show() end
    return true
end
local function finish(msg)
    B.run = nil
    if B.driver then B.driver:Hide() end
    say(msg)
end
function B.Stop() if B.run then finish(L["Stopped."]) end return true end
-- a click on Collect / a kind row
function B.Collect(group)
    if not B.open then return false end
    if B.run then return B.Stop() end
    return begin({ group = group or "all" })
end
-- Take all on one letter (player letters too; never COD, GM or held gold)
function B.TakeLetter(key) if not B.open then return false end return begin({ keys = { [key] = true } }) end

-- the next request for a take run -> { what = "money" | "item" | "loot", m, a } or nil, items left that did not fit
local function nextTake(run, letters)
    local room, g = B.Room(), run.group
    for _, m in ipairs(letters) do -- gold first
        if g ~= "items" and B.Collectable(m, run) and m.money > 0 then
            if g ~= "gold" and m.items > 0 and allFit(m, B.Room(), run.skip) then return { what = "loot", m = m } end
            return { what = "money", m = m }
        end
    end
    if g == "gold" then return nil, 0 end
    local left = 0
    for _, m in ipairs(letters) do
        if B.Collectable(m, run) and m.items > 0 then
            if not m.hidden and allFit(m, B.Room(), run.skip) then return { what = "loot", m = m } end -- hidden gold: never in a loot
            for _, a in ipairs(m.att) do
                if not run.skip[a.id] then
                    if B.Fits(room, a.id, a.count) then return { what = "item", m = m, a = a } end
                    left = left + 1
                end
            end
        end
    end
    return nil, left
end
local function progress(run, letters)
    local left = 0
    for _, m in ipairs(letters) do if B.Collectable(m, run) then left = left + 1 end end
    run.total = math.max(run.total, run.n + left)
    return string.format(L["Collecting: %.0f of %.0f letters, +%s, %.0f items"], run.total - left, run.total, gold(run.goldIn), run.itemsIn)
end
local function done(run, left)
    local s, t = B.Shown()
    local still = 0 -- letters a run may take that are still there (items that did not fit, refused items): not done
    for _, m in ipairs(B.Letters()) do if B.Collectable(m, run) then still = still + 1 end end
    local msg = string.format(L["Done: %.0f of %.0f letters, +%s, %.0f items."], math.max(0, run.total - still), run.total, gold(run.goldIn), run.itemsIn)
    if (left or 0) > 0 then msg = msg .. " " .. string.format(L["Bags full: %.0f items stayed in the mail."], left) end
    if t > s then msg = msg .. " " .. string.format(L["%.0f more letters are on the server; open the mailbox again in a minute."], t - s) end
    finish(msg)
    -- F382: the repost loop (F363) listens for this; B.lastDone is the payload (counts only: never a name or a letter)
    B.lastDone = { group = run.group or (run.keys and "letters") or "all", letters = run.total, gold = run.goldIn or 0, items = run.itemsIn or 0,
        left = left or 0, waiting = t - s, complete = (left or 0) == 0 and t <= s }
    if ns.Fire then pcall(ns.Fire, "MAIL_COLLECT_DONE") end
end

-- one tick (the driver's OnUpdate; tests call it with their clock)
function B.Step(now)
    local run = B.run
    if not run then return end
    if not B.open or run.visit ~= B.visit then return finish(L["Mailbox closed."]) end
    now = now or gametime()
    if opt("mailPauseCombat", true) and pc(_G.InCombatLockdown) then say(L["Paused: in combat (resumes after)."]); return end
    local M = _G.C_Mail
    if M and M.IsCommandPending and pc(M.IsCommandPending) then return end
    if now - run.at < B.Pace() - 1e-6 then return end
    if run.wait == "update" then
        if now < run.waitUntil then return end
        run.wait = nil -- no answer: carry on as if it came
    elseif run.wait == "timer" then
        if now < run.waitUntil then say(string.format(L["Waiting for the server: %.0f s"], math.ceil(run.waitUntil - now))); return end
        run.wait = nil
        return B.CheckInbox(run, now)
    end
    local letters = B.Letters()
    if run.op ~= "take" then -- return / delete over the selection, re-found by key each step
        for _, m in ipairs(letters) do
            if run.keys[m.key] and (run.op == "return" and B.CanReturn(m) or run.op == "delete" and B.CanDelete(m)) then
                run.keys[m.key] = nil
                run.at, run.n = now, run.n + 1
                if run.op == "return" then if m.held then B.Log("returned", m) end; pc(_G.ReturnInboxItem, m.i) else pc(_G.DeleteInboxItem, m.i) end
                say(string.format(run.op == "return" and L["Returning: %.0f of %.0f"] or L["Deleting: %.0f of %.0f"], run.n, run.total))
                return
            end
        end
        return finish(string.format(run.op == "return" and L["Returned %.0f letters."] or L["Deleted %.0f letters."], run.n))
    end
    local step, left = nextTake(run, letters)
    if not step then
        local s, t = B.Shown()
        if t > s and not run.keys and run.checks < B.MAX_CHECKS then
            local can, secs = true, 0
            if M and M.CanCheckInbox then can, secs = pc(M.CanCheckInbox) end
            if can == false then
                run.wait, run.waitUntil = "timer", now + math.max(1, num(secs) or 60)
                say(string.format(L["Waiting for the server: %.0f s"], math.ceil(run.waitUntil - now)))
                return
            end
            return B.CheckInbox(run, now)
        end
        return done(run, left)
    end
    local m = step.m
    run.at, run.last, run.checks = now, { what = step.what, key = m.key, id = step.a and step.a.id }, 0
    if step.what ~= "item" then run.goldIn = run.goldIn + m.money end
    if step.what == "money" then
        pc(_G.TakeInboxMoney, m.i)
    elseif step.what == "item" then
        run.itemsIn = run.itemsIn + step.a.count
        pc(_G.TakeInboxItem, m.i, step.a.slot)
    else
        for _, a in ipairs(m.att) do run.itemsIn = run.itemsIn + a.count end
        pc(_G.AutoLootMailItem, m.i)
    end
    if run.allowHeld then B.Log("taken", m) end
    if B.run == run then say(progress(run, B.Letters())) end
end
-- ask the server for the letters over the cap: once per allowed window, mailbox open only
function B.CheckInbox(run, now)
    if not B.open then return end
    run.checks = run.checks + 1
    run.wait, run.waitUntil = "update", now + B.UPDATE_WAIT
    say(L["Waiting for the server..."])
    pc(_G.CheckInbox)
end

---------------------------------------------------------------- return, delete, trust, take anyway, select mode
function B.CanReturn(m) return m and m.canReply and not m.returned and not m.gm and (m.money > 0 or m.items > 0 or m.hidden or m.cod > 0) or false end
-- never destroys gold (hidden gold counts as gold) or an unpaid COD; items left: the button asks first (DeleteAsk)
function B.CanDelete(m) return m and not m.gm and m.cod == 0 and m.money == 0 and not m.hidden and pc(_G.InboxItemCanDelete, m.i) and true or false end
function B.DeleteAsk(key)
    local m = B.Find(key)
    if not m then return nil end
    return m.items > 0 and string.format(L["Delete %.0f items?"], m.items) or L["Delete this letter?"]
end
-- one letter, two clicks -> true when it went out
function B.Return(key)
    local m = B.Find(key)
    if not B.CanReturn(m) or not B.Arm("return:" .. key) then return false end
    if m.held then B.Log("returned", m) end
    pc(_G.ReturnInboxItem, m.i)
    return true
end
function B.Delete(key)
    local m = B.Find(key)
    if not B.CanDelete(m) or not B.Arm("delete:" .. key) then return false end
    pc(_G.DeleteInboxItem, m.i)
    return true
end
function B.Trust(key)
    local m = B.Find(key)
    if not m or not B.Arm("trust:" .. key) then return false end
    B.DB().trust[bare(m.sender)] = true
    B.Log("trusted", m)
    if B.Paint then pc(B.Paint) end
    return true
end
function B.TakeAnyway(key)
    local m = B.Find(key)
    if not m or not B.open or not B.Arm("take:" .. key) then return false end
    return begin({ keys = { [key] = true }, allowHeld = true })
end
function B.SetSelectMode(on) B.selectMode = on and true or false; B.sel = {}; if B.Paint then pc(B.Paint) end end
function B.Toggle(key) B.sel[key] = not B.sel[key] or nil; if B.Paint then pc(B.Paint) end end
function B.SelectedCount() local n = 0; for _ in pairs(B.sel) do n = n + 1 end return n end
-- Take / Return / Delete on the ticked letters; Return and Delete want one confirm for the batch
function B.RunSelected(op)
    if not B.open or next(B.sel) == nil or B.run then return false end
    if op ~= "take" and not B.Arm("batch:" .. op) then
        local n, items = 0, 0 -- the confirm names what goes: a Delete destroys the items still attached
        for _, m in ipairs(B.Letters()) do if B.sel[m.key] then n, items = n + 1, items + m.items end end
        say(op == "delete" and string.format(L["Delete %.0f letters and %.0f items? Click Delete again."], n, items)
            or string.format(L["Return %.0f letters? Click Return again."], n))
        return false
    end
    local keys = {}
    for k in pairs(B.sel) do keys[k] = true end
    B.sel = {}
    return begin({ op = op, keys = keys })
end
function B.Banner(letters)
    local n, c, first = 0, 0, nil
    for _, m in ipairs(letters or B.Letters()) do if m.held then n, c = n + 1, c + m.money; first = first or m end end
    if n == 0 then return nil end
    return string.format(n == 1 and L["1 letter with %s from someone you don't know. Its gold is held: Return, Trust or Take anyway."]
        or L["%.0f letters with %s from people you don't know. Their gold is held: Return, Trust or Take anyway."], n == 1 and gold(c) or n, n == 1 and nil or gold(c)), first
end

---------------------------------------------------------------- the snapshot (the one writer; F055 + the alt store)
function B.Snapshot(letters)
    local A = ns.Alts
    if A and A.ScanMail then return A.ScanMail(letters) end
    local snap = { t = num(pc(_G.time)) or 0, letters = {} }
    for k, m in ipairs(letters) do if k <= 50 then snap.letters[k] = { exp = snap.t + math.floor(m.days * 86400), money = m.money, cod = m.cod, items = m.items } end end
    _G.TorporSimCharDB = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}
    _G.TorporSimCharDB.mailSnap = snap
end

---------------------------------------------------------------- events
function B.OnEvent(e, a1, a2)
    if e == "MAIL_SHOW" then
        B.open, B.visit, B.arm = true, B.visit + 1, nil
        if B.Mount then pc(B.Mount) end
    elseif e == "MAIL_CLOSED" then -- may fire twice
        if B.run then finish(L["Mailbox closed."]) end
        B.open, B.arm, B.sel, B.selectMode = false, nil, {}, false
    elseif e == "MAIL_INBOX_UPDATE" then
        -- a /reload with the mailbox open sends no MAIL_SHOW; outside a mailbox the list is empty or stale and never read
        if not B.open and _G.MailFrame and pc(_G.MailFrame.IsShown, _G.MailFrame) then B.OnEvent("MAIL_SHOW") end
        if not B.open then return end
        local letters = B.Letters()
        B.Snapshot(letters)
        for _, m in ipairs(letters) do if m.held and not B.heldSeen[m.key] then B.heldSeen[m.key] = true; B.Log("held", m) end end
        local r = B.run
        if r and r.wait == "update" then r.wait = nil end
        if B.Paint then pc(B.Paint) end
    elseif e == "MAIL_SUCCESS" then
        if B.run then B.run.last = nil end
    elseif e == "MAIL_FAILED" then
        local r = B.run
        if not r then return end
        local id = num(a1)
        if id and r.last and r.last.what ~= "money" then r.skip[id] = true; r.last = nil
        else finish(L["The server said no; try again."]) end
    elseif e == "UI_ERROR_MESSAGE" then -- bag full / unique item: like MAIL_FAILED for that item
        local r, msg = B.run, a2 or a1
        if r and r.last and r.last.id and (msg == _G.ERR_INV_FULL or msg == _G.ERR_ITEM_MAX_COUNT) then r.skip[r.last.id] = true; r.last = nil end
    end
end

---------------------------------------------------------------- the bar on the Inbox tab (our window) or Blizzard's InboxFrame
local function groupLabel(g) for _, x in ipairs(B.GROUPS) do if x[1] == g then return L[x[2]] end end return g end
B.GroupLabel = groupLabel
function B.Mount()
    local Th, MV = ns.Theme, ns.MailView
    if B.bar or not (Th and Th.Button and _G.CreateFrame) then return end
    local host = _G.InboxFrame or (MV and MV.panes and MV.panes.inbox) or _G.UIParent
    local bar = _G.CreateFrame("Frame", nil, host)
    bar:SetSize(480, 24)
    bar:SetPoint("TOPRIGHT", host, "TOPRIGHT", -46, -28)
    B.bar = bar
    local function btn(label, w, fn, primary) return Th.Button(bar, label, w, fn, primary, 22) end
    bar.collect = btn(L["Collect"], 82, function() B.Collect(B.DB().collectKind or "all") end, true)
    bar.collect:SetPoint("LEFT", 0, 0)
    bar.collect.tip = L["Take gold and items from the mail (never COD or GM mail, never gold from strangers). Gold first."]
    bar.kind = btn(L["Kind"], 46, function() bar.menu:SetShown(not bar.menu:IsShown()); B.Paint() end)
    bar.kind:SetPoint("LEFT", bar.collect, "RIGHT", 2, 0)
    bar.kind.tip = L["Collect one kind of mail"]
    bar.sel = btn(L["Select"], 56, function() B.SetSelectMode(not B.selectMode) end)
    bar.sel:SetPoint("LEFT", bar.kind, "RIGHT", 6, 0)
    bar.sel.tip = L["Tick letters, then Take, Return or Delete them. A player letter goes away once emptied."]
    bar.ops = {}
    local x = bar.sel
    for _, op in ipairs({ { "take", L["Take"] }, { "return", L["Return"] }, { "delete", L["Delete"] } }) do
        local b = btn(op[2], 56, function() B.RunSelected(op[1]) end)
        b:SetPoint("LEFT", x, "RIGHT", 4, 0); x = b
        b.op = op[1]
        bar.ops[#bar.ops + 1] = b
    end
    bar.status = Th.Text(bar, "", Th.C.muted)
    bar.status:SetWidth(250); bar.status:SetWordWrap(false) -- placed after the last shown button (Paint)
    -- the kind menu: each row with its count, grey at 0
    local menu = _G.CreateFrame("Frame", nil, bar, "BackdropTemplate")
    menu:SetSize(230, #B.GROUPS * 22 + 8); menu:SetPoint("TOPLEFT", bar.kind, "BOTTOMLEFT", 0, -2)
    menu:SetFrameStrata("DIALOG")
    pc(Th.Backdrop, menu, Th.C.panel, Th.C.border); menu:Hide()
    menu.rows = {}
    for k, g in ipairs(B.GROUPS) do
        local r = Th.Button(menu, "", 222, function() menu:Hide(); B.DB().collectKind = g[1]; B.Collect(g[1]) end, false, 20)
        r:SetPoint("TOPLEFT", 4, -4 - (k - 1) * 22)
        menu.rows[k] = r
    end
    bar.menu = menu
    -- the stranger-gold banner (F366)
    local bn = _G.CreateFrame("Frame", nil, bar, "BackdropTemplate")
    bn:SetSize(390, 86)
    pc(Th.Backdrop, bn, Th.C.panel2, Th.C.red)
    bn.text = Th.Text(bn, "", Th.C.text); bn.text:SetPoint("TOPLEFT", 8, -6); bn.text:SetWidth(374)
    bn.who = Th.Text(bn, "", Th.C.muted); bn.who:SetPoint("TOPLEFT", 8, -36); bn.who:SetWidth(374); bn.who:SetWordWrap(false)
    local function act(label, fn, prev)
        local b = Th.Button(bn, label, 86, function() if bn.key then fn(bn.key) end end, false, 20)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("BOTTOMLEFT", 8, 6) end
        return b
    end
    bn.ret = act(L["Return"], B.Return); bn.trust = act(L["Trust"], B.Trust, bn.ret); bn.take = act(L["Take anyway"], B.TakeAnyway, bn.trust)
    bn.ret.tip = L["Send the letter back to its sender (click twice)"]
    bn.trust.tip = L["Trust this sender from now on; their gold is collected as normal (click twice)"]
    bn.take.tip = L["Take this gold anyway (click twice). It stays in the local log."]
    bn.copy = Th.Button(bn, L["Copy log"], 86, function() B.ShowLog() end, false, 20); bn.copy:SetPoint("LEFT", bn.take, "RIGHT", 4, 0)
    bn.copy.tip = L["The local log of held, returned, trusted and taken stranger gold as plain text, for a ticket. Never synced."]
    bn:Hide()
    bar.banner = bn
    -- in our window: the tab row, right of Inbox | Send; the banner at the foot of the letter pane (Paint)
    if MV and MV.Dock then MV.Dock("collect", bar, function(fr, h) fr:SetPoint("TOPLEFT", h, "TOPLEFT", 200, 30) end, "inbox") end
    B.driver = _G.CreateFrame("Frame", nil, _G.UIParent) -- not under the bar: a run keeps stepping while the Send tab shows
    B.driver:Hide()
    B.driver:SetScript("OnUpdate", function() pc(B.Step) end)
    B.Paint()
end
-- the log as text in a box to select and copy (Ctrl+C); one box, reused
function B.ShowLog()
    local Th = ns.Theme
    local bn = B.bar and B.bar.banner
    if not bn then return end
    if not bn.box then
        local box = _G.CreateFrame("EditBox", nil, bn, "BackdropTemplate")
        box:SetSize(374, 120); box:SetPoint("BOTTOMLEFT", bn, "TOPLEFT", 0, 4)
        pc(Th.Backdrop, box, Th.C.bg, Th.C.border)
        box:SetMultiLine(true); box:SetAutoFocus(true); box:SetFontObject("GameFontHighlightSmall")
        box:SetScript("OnEscapePressed", function(s) s:Hide() end)
        bn.box = box
    end
    bn.box:SetText(B.LogText() ~= "" and B.LogText() or L["The log is empty."])
    bn.box:Show(); pc(bn.box.HighlightText, bn.box)
end

function B.Paint()
    local bar = B.bar
    if not bar then return end
    local letters = B.open and B.Letters() or {} -- one inbox read for the bar and the banner
    local c = B.open and B.Counts(letters) or { all = 0, held = 0 }
    local kind = B.DB().collectKind or "all"
    bar.collect:SetText(B.run and L["Stop"] or (kind == "all" and string.format(L["Collect (%.0f)"], c.all or 0) or L["Collect"] .. ": " .. string.format("%.0f", c[kind] or 0)))
    bar.collect:SetEnabled(B.run ~= nil or (c[kind] or 0) > 0 or (c.waiting or 0) > 0) -- letters over the cap: Collect fetches them
    bar.collect.tip = B.run and L["Stop collecting"] or (L["Collect"] .. ": " .. groupLabel(kind))
    bar.kind:SetShown(not B.selectMode); bar.collect:SetShown(not B.selectMode)
    bar.sel:SetText(B.selectMode and L["Done"] or L["Select"])
    if B.selectMode then bar.sel:ClearAllPoints(); bar.sel:SetPoint("LEFT", bar, "LEFT", 0, 0)
    else bar.sel:ClearAllPoints(); bar.sel:SetPoint("LEFT", bar.kind, "RIGHT", 6, 0) end
    local n = B.SelectedCount()
    bar.status:ClearAllPoints()
    bar.status:SetPoint("LEFT", B.selectMode and bar.ops[#bar.ops] or bar.sel, "RIGHT", 8, 0)
    for _, b in ipairs(bar.ops) do
        b:SetShown(B.selectMode)
        b:SetEnabled(n > 0 and not B.run)
        local armed = b.op ~= "take" and B.Armed("batch:" .. b.op)
        b:SetText(armed and string.format(L["Sure? %.0f"], n) or (b.op == "take" and L["Take"] or b.op == "return" and L["Return"] or L["Delete"]))
    end
    for k, g in ipairs(B.GROUPS) do
        local r = bar.menu.rows[k]
        r:SetText(string.format("%s (%.0f)", groupLabel(g[1]), c[g[1]] or 0))
        r:SetEnabled((c[g[1]] or 0) > 0)
    end
    bar.status:SetText(B.status ~= "" and B.status or (B.selectMode and string.format(L["%.0f ticked"], n) or ""))
    local text, first = nil, nil
    if B.open then text, first = B.Banner(letters) end
    local bn, MV = bar.banner, ns.MailView
    local at = MV and MV.open and MV.detail or bar
    if bn.at ~= at then
        bn.at = at; bn:ClearAllPoints()
        if at == bar then bn:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6) else bn:SetPoint("BOTTOMLEFT", at, "BOTTOMLEFT", 2, 2) end
    end
    bn:SetShown(text ~= nil)
    if text then
        bn.key = first.key
        bn.text:SetText(text)
        bn.who:SetText(string.format(L["First: %s, %s"], first.sender, gold(first.money)))
        bn.ret:SetEnabled(B.CanReturn(first))
        bn.ret:SetText(B.Armed("return:" .. first.key) and L["Confirm"] or L["Return"])
        bn.trust:SetText(B.Armed("trust:" .. first.key) and L["Confirm"] or L["Trust"])
        bn.take:SetText(B.Armed("take:" .. first.key) and L["Confirm"] or L["Take anyway"])
    end
    if MV and MV.open and MV.Paint and not B.painting then B.painting = true; pc(MV.Paint); B.painting = false end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "MAIL_SUCCESS", "MAIL_FAILED", "UI_ERROR_MESSAGE", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1, a2) pcall(B.OnEvent, e, a1, a2) end)
    end)
end

---------------------------------------------------------------- John tools (F300): counts only (no names, no log); collect is a button the player clicks
local TL = ns.Tools
if TL and TL.Register then
    local groups = {}
    for _, g in ipairs(B.GROUPS) do groups[#groups + 1] = g[1] end
    TL.Register("mailbox.counts", { kind = "read", desc = "Mailbox open: letters to collect per kind (all, ah_sold, ah_won, ah_back, ah_outbid, gold, items, own, system, players), held stranger-gold letters, letters waiting over the 50 cap, the collect status",
        returns = "{ open, all, ah_sold, ..., held, waiting, letters, running, status }",
        run = function()
            if not B.open then return { open = false } end
            local c = B.Counts()
            c.open, c.running, c.status = true, B.run ~= nil, B.status
            return c
        end })
    TL.Register("mailbox.collect", { kind = "prepare", desc = "Put a Collect button for one kind of mail in the John window (the player clicks it; never COD, GM or stranger gold)",
        args = { group = { type = "enum", values = groups, req = true } }, returns = "a button",
        run = function(a)
            local n = B.open and B.Counts()[a.group] or 0
            return { label = string.format("%s: %s (%.0f)", L["Collect"], groupLabel(a.group), n), click = function() B.Collect(a.group) end }
        end })
    TL.Register("mailbox.last_done", { kind = "read", desc = "The last finished mail collect run: kind, letters, items, whether everything was taken (no names, no gold amount)",
        returns = "{ group, letters, items, left, waiting, complete } | { none = true }",
        run = function() local d = B.lastDone; if not d then return { none = true } end return { group = d.group, letters = d.letters, items = d.items, left = d.left, waiting = d.waiting, complete = d.complete } end })
    TL.Register("mailbox.stop", { kind = "action", desc = "Stop a running mail collect", returns = "true", run = function() return B.Stop() end })
end

return B
