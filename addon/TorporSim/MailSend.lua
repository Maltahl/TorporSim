-- TorporSim: the mail window's Send tab (F309, merged F367 postage + COD helper). Spec: wow-forever-cleanroom/specs/mail-send.md
-- sections 1, 6, 7. The client owns the 12 attachment slots (read with GetSendMailItem, never copied); right-click a bag item while
-- the tab shows to attach it (the client does that because Blizzard's hidden Send panel is "showing"), or drop it on a slot.
-- Postage is always GetSendMailPrice() - GetSendMailMoney(), re-read after every MAIL_SEND_INFO_UPDATE. SendMail runs only inside
-- the Send button's OnClick, one letter in flight until MAIL_SEND_SUCCESS / MAIL_FAILED. COD only with C_Mail.IsCODEnabled() and an
-- item attached; the COD helper suggests sum(count x guild price or AH price) x % (+ postage), flags unpriced items, warns on own alts.
-- Address book + To autocomplete: MailBook.lua (F365).
-- F056 (merged F368) send queue, spec mail-send.md sections 3 and 5: "Plan letters" builds letters from the Transfer jobs and the
-- routing rules (Transfer.Route) into TorporSimCharDB.mailQueue. The first letter is filled when the tab opens and after each
-- MAIL_SEND_SUCCESS (To, subject, money, then one stack per MAIL_SEND_INFO_UPDATE); the player presses "Send (1 of N)": one click, one
-- SendMail. MAIL_FAILED keeps the letter and stops the filling until Retry or Skip; no answer in 30 s stops it too. Never fills over a
-- letter the player started, never sends on a timer.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local S = { form = { to = "", subject = "", body = "", money = 0, cod = 0, mode = "gold" } }
ns.MailSend = S
S.SLOTS = 12

local function pc(f, ...) if type(f) ~= "function" then return nil end local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2) end end
local function num(v) return tonumber(v) end
local function coin(c) local T = ns.Theme; return T and T.Coin and T.Coin(c) or (tostring(c) .. "c") end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.mail) ~= "table" then d.mail = {} end
    return d.mail
end

-- the client's send slots -> { { slot, id, count, name, texture } }
function S.Attached()
    local out = {}
    for s = 1, num(_G.ATTACHMENTS_MAX_SEND) or S.SLOTS do
        local name, id, tex, count = pc(_G.GetSendMailItem, s)
        if name or id then out[#out + 1] = { slot = s, id = num(id), count = num(count) or 1, name = name, texture = tex } end
    end
    return out
end
function S.Postage() return math.max(0, (num(pc(_G.GetSendMailPrice)) or 0) - (num(pc(_G.GetSendMailMoney)) or 0)) end
function S.PostageText()
    local n = #S.Attached()
    return string.format(L["Postage: %s (%.0f items)"], coin(S.Postage()), n)
end
function S.CodAllowed()
    local M = _G.C_Mail
    return (M and M.IsCODEnabled and pc(M.IsCODEnabled)) and #S.Attached() > 0 or false
end
function S.SetMode(m)
    local f = S.form
    f.mode = m == "cod" and "cod" or "gold"
    if f.mode == "cod" then f.money = 0 else f.cod = 0 end -- gold and COD never both
    if S.Refresh then pc(S.Refresh) end
end

local function isMe(to)
    if ns.IsMe then local ok, v = pcall(ns.IsMe, to); if ok then return v and true or false end end
    local me = tostring(pc(_G.UnitName, "player") or "")
    return me ~= "" and (to == me or to:match("^[^-]+") == me)
end
function S.Subject()
    local f = S.form
    if f.subject ~= "" then return f.subject end
    local a = S.Attached()[1]
    if a then return a.name or (L["Item"] .. " " .. tostring(a.id)) end
    if f.mode == "gold" and f.money > 0 then return string.format(L["Gold: %s"], S.MoneyText(f.money)) end
    return ""
end
-- -> true | false, the reason shown under the greyed Send button
function S.Check()
    local f = S.form
    if S.flight then return false, L["Sending..."] end
    if S.locked then return false, L["The mailbox holds the attachments (answer the game's dialog)"] end
    if f.to == "" then return false, L["Type a name in To"] end
    if isMe(f.to) then return false, L["That is you"] end
    if S.cur and S.cur.gold and f.mode == "gold" then -- F382: the wallet may have dropped since the fill: never send below the floor
        local amt = S.GoldNow(S.cur)
        if amt <= 0 then return false, L["Below your gold floor: nothing to send"] end
        if f.money > amt then f.money = amt; f.subject = string.format(L["Gold: %s"], S.MoneyText(amt)); S.cur.money = amt end
    end
    if f.mode == "cod" and f.cod > 0 and not S.CodAllowed() then return false, L["COD needs an attached item"] end
    local post, gold = S.Postage(), f.mode == "gold" and f.money or 0
    local have = num(pc(_G.GetMoney)) or 0
    if have < post + gold then return false, string.format(L["Not enough money: postage %s + gold %s"], coin(post), coin(gold)) end
    if S.Subject() == "" then return false, L["Type a subject"] end
    return true
end
-- COD to one of my own characters costs postage both ways
function S.Warning()
    local f, G = S.form, ns.Ledger
    if f.mode ~= "cod" or f.cod <= 0 or f.to == "" then return nil end
    if G and G.IsOwn and pc(G.IsOwn, f.to) then return L["COD to your own character costs you postage both ways"] end
end

-- unit price: the guild's newest shared price, else our AH suggestion -> copper, "guild" | "ah" | nil
function S.UnitPrice(id)
    local GP, R = ns.GuildPrices, ns.PriceRule
    local _, gmin = pc(GP and GP.Source, id)
    if num(gmin) and gmin > 0 then return gmin, "guild" end
    local p = num(pc(R and R.Suggest, id)) or num(pc(ns.Market and ns.Market.Price, id))
    if p and p > 0 then return p, "ah" end
end
-- -> { total, unpriced, lines = { { id, count, unit, src } } }; pct of the sum (100 = as is), + postage when asked
function S.CodSuggest(pct, addPostage)
    local out = { total = 0, unpriced = 0, lines = {} }
    local sum = 0
    for _, a in ipairs(S.Attached()) do
        local unit, src = S.UnitPrice(a.id)
        out.lines[#out.lines + 1] = { id = a.id, count = a.count, unit = unit, src = src, name = a.name }
        if unit then sum = sum + unit * a.count else out.unpriced = out.unpriced + 1 end
    end
    out.total = math.floor(sum * (num(pct) or 100) / 100 + 0.5) + (addPostage and S.Postage() or 0)
    return out
end

-- Transfer / Orders "Prepare mail" fill the form (they attach through the client themselves); never sends
function S.Fill(m)
    local f = S.form
    f.to, f.subject = tostring(m.to or ""), tostring(m.subject or "")
    local cod = num(m.cod) or 0
    f.mode = cod > 0 and "cod" or "gold"
    f.cod, f.money = cod, cod > 0 and 0 or (num(m.money) or 0)
    if ns.MailView and ns.MailView.ShowTab then pc(ns.MailView.ShowTab, "send") end
    if S.Refresh then pc(S.Refresh) end
end
function S.Clear()
    local f = S.form
    S.cur, S.chain = nil, nil -- the queued letter waits; Plan letters or the next visit fills it again
    f.to, f.subject, f.body, f.money, f.cod, f.mode = "", "", "", 0, 0, "gold"
    pc(_G.ClearSendMail)
    if S.Refresh then pc(S.Refresh) end
end

---------------------------------------------------------------- F056 send queue
S.NO_ANSWER = 30
function S.Queue()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.mailQueue) ~= "table" then c.mailQueue = {} end
    return c.mailQueue
end
local CC = function() return _G.C_Container or {} end
local function bagSlots()
    local out = {}
    for _, b in ipairs(ns.BagIDs and ns.BagIDs() or { 0, 1, 2, 3, 4 }) do
        for sl = 1, num(pc(CC().GetContainerNumSlots, b)) or 0 do
            local d = pc(CC().GetContainerItemInfo, b, sl)
            if type(d) == "table" and num(d.itemID) and not d.isLocked then out[#out + 1] = { bag = b, slot = sl, id = num(d.itemID), count = num(d.stackCount) or 1 } end
        end
    end
    return out
end
-- the letter's bag picks, planned now (never trusted from before): the same count first, else any stack of that item
function S.Picks(l)
    local free, out, used = bagSlots(), {}, {}
    for _, it in ipairs(l.items or {}) do
        local hit
        for k, x in ipairs(free) do if not used[k] and x.id == it.id and x.count == it.count then hit = k; break end end
        if not hit then for k, x in ipairs(free) do if not used[k] and x.id == it.id then hit = k; break end end end
        if hit then used[hit] = true; out[#out + 1] = free[hit] end
    end
    return out
end
local function sendEmpty() return #S.Attached() == 0 end
-- fill the first queued letter (no click needed: it only fills). Not over a letter the player started, not while one is in flight,
-- not after a failure until Retry / Skip.
function S.FillNext()
    if S.flight or S.stopped or S.locked then return false end
    local l = S.Queue()[1]
    if not l then S.cur = nil; return false end
    if S.cur == l and S.chain then return true end -- already on the form: filling again would attach more stacks
    if S.cur ~= l and (not sendEmpty() or (S.form.to ~= "" and not S.cur)) then return false end
    if pc(_G.InCombatLockdown) then return false end
    if l.gold then -- the amount is re-planned now from the wallet, never trusted from Plan
        local amt = S.GoldNow(l)
        if amt <= 0 then table.remove(S.Queue(), 1); return S.FillNext() end
        l.money, l.subject = amt, string.format(L["Gold: %s"], S.MoneyText(amt))
    end
    local f = S.form
    S.cur = l
    f.to, f.subject, f.body, f.mode, f.money, f.cod = tostring(l.to or ""), tostring(l.subject or ""), "", "gold", num(l.money) or 0, 0
    local X = ns.Transfer
    S.chain = { picks = S.Picks(l), k = 0, before = {} }
    for _, p in ipairs(S.chain.picks) do S.chain.before[p.id] = S.chain.before[p.id] or (X and X.BagCount and X.BagCount(p.id)) or 0 end
    S.AttachNext()
    if S.Refresh then pc(S.Refresh) end
    return true
end
-- one stack into the first empty send slot, then wait for MAIL_SEND_INFO_UPDATE showing it there
function S.AttachNext()
    local c = S.chain
    if not c then return end
    c.wait = nil
    c.k = c.k + 1
    local p = c.picks[c.k]
    if not p then return end
    local d = pc(CC().GetContainerItemInfo, p.bag, p.slot)
    if type(d) ~= "table" or num(d.itemID) ~= p.id or d.isLocked then return S.AttachNext() end -- the slot changed: skip it
    local free
    for i = 1, num(_G.ATTACHMENTS_MAX_SEND) or S.SLOTS do if not pc(_G.GetSendMailItem, i) then free = i; break end end
    if not free then return end
    pc(_G.ClearCursor)
    pc(CC().PickupContainerItem, p.bag, p.slot)
    local kind, cid = pc(_G.GetCursorInfo)
    if kind ~= "item" or num(cid) ~= p.id then pc(_G.ClearCursor); return S.AttachNext() end
    c.wait = { slot = free, id = p.id }
    pc(_G.ClickSendMailItemButton, free)
    if pc(_G.GetCursorInfo) then pc(_G.ClearCursor); S.chain = nil end -- the client refused it: stop here
end
local function later(d, fn) local C = _G.C_Timer; if C and C.After then C.After(d, fn) else fn() end end
function S.OnInfoUpdate()
    local c = S.chain
    local w = c and c.wait
    if not w then return end
    local _, id = pc(_G.GetSendMailItem, w.slot)
    if num(id) == w.id then c.wait = nil; later(0, function() if S.chain == c then S.AttachNext() end end) end
end
function S.Retry() S.stopped = nil; S.cur = nil; pc(_G.ClearSendMail); S.form.to = ""; S.FillNext() end
function S.Skip()
    local q = S.Queue()
    local first = table.remove(q, 1)
    if first then q[#q + 1] = first end
    S.stopped, S.cur, S.chain = nil, nil, nil
    pc(_G.ClearSendMail); S.form.to = ""
    S.FillNext()
end
function S.Remove(i)
    local q = S.Queue()
    local l = table.remove(q, i or 1)
    if l and l == S.cur then S.cur, S.chain, S.stopped = nil, nil, nil; pc(_G.ClearSendMail); S.form.to = ""; S.FillNext() end
    if S.Refresh then pc(S.Refresh) end
end
-- "Plan letters": rebuild the queue from the Transfer jobs and the rules (the letter being filled keeps its place)
function S.Plan()
    local X = ns.Transfer
    local letters, bank
    if X and X.QueueLetters then letters, bank = pc(X.QueueLetters) end
    letters = letters or {}
    S.bankPlan = type(bank) == "table" and bank or { stacks = 0, count = 0 }
    local q = S.Queue()
    for i = #q, 1, -1 do q[i] = nil end
    for _, l in ipairs(letters) do q[#q + 1] = l end
    for _, l in ipairs(S.GoldLetters(letters)) do q[#q + 1] = l end
    if S.cur then S.cur, S.chain = nil, nil; pc(_G.ClearSendMail); S.form.to = "" end
    if not S.flight then S.stopped = nil end
    S.FillNext()
    if S.Refresh then pc(S.Refresh) end
    return #q
end
-- footer numbers: letters, stacks, postage (the client's rate for the letter now on the form, x each letter's stacks)
function S.QueueTotals()
    local n, st = 0, 0
    for _, l in ipairs(S.Queue()) do n = n + 1; st = st + #(l.items or {}) end
    return n, st
end

---------------------------------------------------------------- F382 keep X gold per character, send the rest (and top up alts under their floor)
-- TorporSimDB.mail.gold[char key] = { keep = copper, to = "First Surname" (optional) }. Only this account's own data: never uploaded.
-- With a recipient: everything above the floor (less postage) goes to that character. Without: what this character can spare above
-- its floor tops up each same-realm alt whose last seen gold is under its own floor. Letters are queued; Send is one click each.
S.MIN_GOLD_LETTER = 100 -- copper: under 1s is not worth a letter
local function goldDB()
    local d = db()
    if type(d.gold) ~= "table" then d.gold = {} end
    return d.gold
end
local function meKey() local X = ns.Transfer; return X and X.Me and X.Me() or (ns.CharKey and ns.CharKey()) or "?" end
function S.Gold(key) local e = goldDB()[key or meKey()]; return type(e) == "table" and e or nil end
-- keep = copper (nil clears this character's floor), to = recipient name or nil -> true | nil, why
function S.SetGold(keep, to, ownOnly)
    local k = meKey()
    if keep == nil then goldDB()[k] = nil; return true end
    keep = num(keep)
    if not keep or keep < 0 or keep ~= keep then return nil, L["Not a gold amount"] end
    to = type(to) == "string" and to:match("^%s*(.-)%s*$") or nil
    if to == "" then to = nil end
    if to and #to > 40 then return nil, L["Name too long"] end
    if to and isMe(to) then return nil, L["That is you"] end
    if to and ownOnly then -- John's path: only one of my own same-realm characters, by name
        local X = ns.Transfer
        local chars, hit = X and X.Chars() or {}, nil
        for _, d in ipairs(X and X.Destinations(chars, meKey()) or {}) do
            local full = X.FullName(chars, d.key)
            if full:lower() == to:lower() or tostring(d.name):lower() == to:lower() then hit = full; break end
        end
        if not hit then return nil, L["Not one of your characters"] end
        to = hit
    end
    goldDB()[k] = { keep = math.floor(keep), to = to }
    if S.Refresh then pc(S.Refresh) end
    return true
end
local function postRate() local X = ns.Transfer; return X and X.POSTAGE or 30 end
-- what a gold letter may carry now: the wallet above the floor, less the postage of this letter (the client's number when it shows one)
function S.GoldNow(l)
    local have = num(pc(_G.GetMoney)) or 0
    local post = math.max(postRate(), S.Postage())
    local amt = have - (num(l.keep) or 0) - post
    if num(l.cap) and amt > l.cap then amt = l.cap end
    return amt >= S.MIN_GOLD_LETTER and math.floor(amt) or 0
end
-- planned item letters hold back their postage -> the gold letters (0..n), after those
function S.GoldLetters(itemLetters)
    local out = {}
    local mine = S.Gold()
    if not mine or not mine.keep then return out end
    local X = ns.Transfer
    local have = num(pc(_G.GetMoney)) or 0
    for _, l in ipairs(itemLetters or {}) do have = have - postRate() * math.max(1, #(l.items or {})) - (num(l.money) or 0) end
    local function add(to, spare, why, cap)
        local l = { to = to, items = {}, money = 0, gold = true, keep = mine.keep, cap = cap, why = why }
        local amt = spare - postRate()
        if cap and amt > cap then amt = cap end
        if amt < S.MIN_GOLD_LETTER then return end
        amt = math.floor(amt)
        l.money, l.subject = amt, string.format(L["Gold: %s"], S.MoneyText(amt))
        out[#out + 1] = l
        have = have - amt - postRate()
    end
    if mine.to and mine.to ~= "" then
        if not isMe(mine.to) then add(mine.to, have - mine.keep, L["keep gold"]) end
        return out
    end
    local chars = X and X.Chars() or {}
    local list = X and X.Destinations(chars, meKey()) or {}
    for _, d in ipairs(list) do
        local e, f = chars[d.key], S.Gold(d.key)
        local lack = f and e and num(e.money) and (f.keep - e.money) or 0
        if lack > 0 then add(X.FullName(chars, d.key), have - mine.keep, L["top-up to the gold floor"], lack) end
    end
    return out
end

-- the Send button's OnClick (a hardware click): money/COD into the client, then one SendMail
function S.Send()
    local ok, why = S.Check()
    if not ok then return false, why end
    local f = S.form
    pc(_G.SetSendMailCOD, f.mode == "cod" and f.cod or 0)
    pc(_G.SetSendMailMoney, f.mode == "gold" and f.money or 0) -- 0 too: an amount left from an unsent letter never goes out
    S.flight = true
    S.sendN = (S.sendN or 0) + 1
    local n = S.sendN
    later(S.NO_ANSWER, function() -- no MAIL_SEND_SUCCESS / MAIL_FAILED: stop, never resend by itself
        if S.flight and S.sendN == n then S.flight, S.stopped = nil, "noanswer"; if S.Refresh then pc(S.Refresh) end end
    end)
    local subj = S.Subject()
    pcall(_G.SendMail, f.to, subj, f.body)
    if S.Refresh then pc(S.Refresh) end
    return true
end

-- "12g 50s 3c", "12.5" (gold), "50s" -> copper | nil
function S.ParseMoney(s)
    s = tostring(s or ""):lower():gsub("%s+", "")
    if s == "" then return 0 end
    if s:match("^%d+%.?%d*$") then return math.floor(tonumber(s) * 10000 + 0.5) end
    local c, rest = 0, s
    for n, u in s:gmatch("(%d+)([gsc])") do c = c + tonumber(n) * (u == "g" and 10000 or u == "s" and 100 or 1) end
    rest = rest:gsub("%d+[gsc]", "")
    return rest == "" and c or nil
end
-- plain text for the edit box and the subject (no colour codes): Orders' plain formatter, "" for nothing
local function moneyText(c)
    c = num(c) or 0
    if c <= 0 then return "" end
    local O = ns.Orders
    return O and O.Money and O.Money(c) or (tostring(c) .. "c")
end
S.MoneyText = moneyText

function S.OnEvent(e)
    if e == "MAIL_SEND_SUCCESS" then
        if S.flight then
            S.flight = nil
            local f = S.form
            if ns.MailBook then pc(ns.MailBook.Sent, f.to) end -- F365: recent + this character's last recipient
            f.to, f.subject, f.body, f.money, f.cod, f.mode = "", "", "", 0, 0, "gold"
            local l, c = S.cur, S.chain
            if l then
                local q = S.Queue()
                for i, x in ipairs(q) do if x == l then table.remove(q, i); break end end
                S.cur, S.chain = nil, nil
                local X = ns.Transfer
                later(0.5, function() -- the bags update just after the event; then the next letter
                    if X and X.TickLetter then pc(X.TickLetter, l, c and c.before or {}) end
                    S.FillNext()
                end)
            end
        end
    elseif e == "MAIL_FAILED" then
        if S.flight and S.cur then S.stopped = "failed" end
        S.flight = nil
    elseif e == "MAIL_SEND_INFO_UPDATE" then S.OnInfoUpdate()
    elseif e == "MAIL_SHOW" then S.stopped, S.cur, S.chain = nil, nil, nil
    elseif e == "MAIL_LOCK_SEND_ITEMS" then S.locked = true
    elseif e == "MAIL_UNLOCK_SEND_ITEMS" then S.locked = nil
    elseif e == "MAIL_CLOSED" then S.flight, S.locked, S.cur, S.chain = nil, nil, nil, nil end
    if S.Refresh then pc(S.Refresh) end
end

---------------------------------------------------------------- the tab (built by MailView into its Send pane)
local function label(p, text, x, y) local t = ns.Theme.Text(p, text, ns.Theme.C.muted); t:SetPoint("TOPLEFT", x, y); return t end
local function edit(p, w, h, x, y, multi)
    local e = _G.CreateFrame("EditBox", nil, p, "BackdropTemplate")
    e:SetSize(w, h); e:SetPoint("TOPLEFT", x, y); e:SetAutoFocus(false)
    if multi and e.SetMultiLine then e:SetMultiLine(true) end
    pc(e.SetFontObject, e, "GameFontHighlightSmall")
    if e.SetTextInsets then e:SetTextInsets(6, 6, 2, 2) end
    ns.Theme.Backdrop(e, ns.Theme.C.bg, ns.Theme.C.border)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return e
end

function S.Build(p)
    local Th = ns.Theme
    S.pane = p
    label(p, L["To"], 12, -12)
    S.toBox = edit(p, 170, 22, 60, -8) -- 170: room for the Book button (F365) before the Subject label
    label(p, L["Subject"], 296, -12)
    S.subjBox = edit(p, 316, 22, 360, -8)
    S.bodyBox = edit(p, 664, 64, 12, -38, true)
    -- 12 slots in two rows: drop a bag item (the cursor) here, click a filled one to take it back (the client does both)
    S.slots = {}
    for i = 1, S.SLOTS do
        local b = _G.CreateFrame("Button", nil, p, "BackdropTemplate")
        b:SetSize(36, 36)
        b:SetPoint("TOPLEFT", 12 + ((i - 1) % 6) * 42, -112 - math.floor((i - 1) / 6) * 42)
        Th.Backdrop(b, Th.C.bg, Th.C.border)
        b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetPoint("TOPLEFT", 2, -2); b.tex:SetPoint("BOTTOMRIGHT", -2, 2)
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); b.count:SetPoint("BOTTOMRIGHT", -2, 2)
        b:SetScript("OnClick", function() pc(_G.ClickSendMailItemButton, i) end)
        if b.RegisterForDrag then b:RegisterForDrag("LeftButton") end
        b:SetScript("OnReceiveDrag", function() pc(_G.ClickSendMailItemButton, i) end)
        b:SetScript("OnEnter", function(self)
            local GT = _G.GameTooltip
            if not GT then return end
            GT:SetOwner(self, "ANCHOR_RIGHT")
            local link = pc(_G.GetSendMailItemLink, i)
            if link and GT.SetHyperlink then pc(GT.SetHyperlink, GT, link) else GT:AddLine(L["Drop an item here, or right-click it in your bags"], 1, 1, 1, true) end
            GT:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        S.slots[i] = b
    end
    -- money: Gold | COD
    local mx = 280
    S.goldBtn = Th.Button(p, L["Send gold"], 90, function() S.SetMode("gold") end, false, 20); S.goldBtn:SetPoint("TOPLEFT", mx, -112)
    S.codBtn = Th.Button(p, L["COD"], 60, function() S.SetMode("cod") end, false, 20); S.codBtn:SetPoint("LEFT", S.goldBtn, "RIGHT", 4, 0)
    S.codBtn.tip = L["Cash on delivery: the receiver pays this to take the items"]
    S.moneyBox = edit(p, 120, 22, mx + 160, -111)
    S.moneyBox.tip = L["12g 50s, or 12.5 (gold)"]
    -- COD helper: suggest from guild/AH prices, x %, + postage
    S.suggestBtn = Th.Button(p, L["Suggest COD"], 100, function() S.ApplySuggest() end, false, 20); S.suggestBtn:SetPoint("TOPLEFT", mx, -140)
    S.suggestBtn.tip = L["Sum of each item: count x guild price (or the AH price), times the %, plus postage when ticked"]
    S.pctBox = edit(p, 44, 20, mx + 106, -140); S.pctBox:SetText(tostring(db().codPct or 100))
    S.pctLabel = label(p, "%", mx + 154, -144)
    S.postChk = Th.Button(p, "", 120, function() db().codPost = not db().codPost; S.Refresh() end, false, 20); S.postChk:SetPoint("TOPLEFT", mx + 172, -140)
    S.suggestText = Th.Text(p, ""); S.suggestText:SetPoint("TOPLEFT", mx, -166); S.suggestText:SetWidth(396); S.suggestText:SetJustifyH("LEFT")
    S.postText = Th.Text(p, "", nil, true); S.postText:SetPoint("TOPLEFT", mx, -200)
    S.warnText = Th.Text(p, "", Th.C.amber or Th.C.gold); S.warnText:SetPoint("TOPLEFT", 12, -226); S.warnText:SetWidth(664)
    S.reasonText = Th.Text(p, "", Th.C.muted); S.reasonText:SetPoint("TOPLEFT", 12, -244); S.reasonText:SetWidth(664)
    S.sendBtn = Th.Button(p, L["Send"], 110, function() S.Send() end, true, 24); S.sendBtn:SetPoint("TOPLEFT", 12, -268)
    S.clearBtn = Th.Button(p, L["Clear"], 80, function() S.Clear() end, false, 24); S.clearBtn:SetPoint("LEFT", S.sendBtn, "RIGHT", 8, 0)
    -- F056: "Plan letters" fills the send queue from the Transfer jobs (Butler > Transfers) and the rules below; Send stays the click
    S.prepBtn = Th.Button(p, L["Plan letters"], 110, function() S.Plan() end, false, 24)
    S.prepBtn:SetPoint("LEFT", S.clearBtn, "RIGHT", 16, 0)
    S.prepBtn.tip = L["Queue letters from your planned transfers and the rules below. Each letter is filled for you; Send is one click each."]
    S.retryBtn = Th.Button(p, L["Retry"], 64, function() S.Retry() end, false, 24); S.retryBtn:SetPoint("LEFT", S.prepBtn, "RIGHT", 16, 0)
    S.skipBtn = Th.Button(p, L["Skip"], 64, function() S.Skip() end, false, 24); S.skipBtn:SetPoint("LEFT", S.retryBtn, "RIGHT", 4, 0)
    S.skipBtn.tip = L["Move this letter to the end of the queue"]
    S.hint = Th.Text(p, L["Right-click a bag item to attach it."], Th.C.muted); S.hint:SetPoint("TOPLEFT", 12, -200)
    S.BuildQueue(p)

    local function bind(box, key, money)
        box:SetScript("OnTextChanged", function(self, user)
            if S.painting then return end
            local t = self:GetText() or ""
            if money then local c = S.ParseMoney(t); if c then S.form[S.form.mode == "cod" and "cod" or "money"] = c end
            else S.form[key] = t end
            S.Refresh(true)
        end)
    end
    bind(S.toBox, "to"); bind(S.subjBox, "subject"); bind(S.bodyBox, "body"); bind(S.moneyBox, nil, true)
    S.pctBox:SetScript("OnTextChanged", function(self) local v = num(self:GetText()); if v and v > 0 and v <= 1000 then db().codPct = v end end)
    S.toBox:SetScript("OnTabPressed", function() S.subjBox:SetFocus() end)
    S.subjBox:SetScript("OnTabPressed", function() S.bodyBox:SetFocus() end)
    if ns.MailBook then pc(ns.MailBook.Attach, p) end -- F365: To autocomplete + the Book button
    S.Refresh()
    return p
end

-- the rules (presets on/off, the role alts) and the queue rows under the form
S.PRESET_LABEL = { crafter = "Mats to the crafter", boe = "BoE flow", recipes = "Recipes to learners", marked = "Marked mail" }
S.PRESET_TIP = { crafter = "Trade goods an alt's craft queue still needs (what it needs minus what it holds) go to that alt",
    boe = "Unbound green+ gear: Butler's Auction verdict goes to the AH alt, the rest to the disenchanter. Never Keep items or gear-set pieces",
    recipes = "A recipe nobody knows goes to an alt with that profession, one copy each",
    marked = "Items marked mail go to the bank alt" }
S.ROLE_LABEL = { bank = "Bank alt", ah = "AH alt", disenchanter = "Disenchanter" }
S.ROWS = 5
function S.BuildQueue(p)
    local Th = ns.Theme
    S.rulesHead = Th.Section(p, L["Send queue"], 12, -304)
    if S.rulesHead.line then S.rulesHead.line:SetPoint("RIGHT", p, "RIGHT", -12, 0) end
    S.presetBtns, S.roleBtns = {}, {}
    local x = 12
    local X = ns.Transfer
    for _, k in ipairs(X and X.PRESETS or {}) do
        local b = Th.Button(p, "", 150, function() local r = X.Rules(); r.on[k] = not r.on[k] or nil; S.Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", x, -324); b.tip = L[S.PRESET_TIP[k]]; S.presetBtns[k] = b; x = x + 156
    end
    x = 12
    for _, k in ipairs(X and X.ROLES or {}) do
        local b = Th.Button(p, "", 200, function() X.CycleRole(k); S.Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", x, -348); b.tip = L["Click: the next of your characters on this realm and faction"]; S.roleBtns[k] = b; x = x + 206
    end
    S.qRows = {}
    for i = 1, S.ROWS do
        local r = _G.CreateFrame("Frame", nil, p)
        r:SetSize(664, 26); r:SetPoint("TOPLEFT", 12, -374 - (i - 1) * 28)
        r.bg = Th.Fill(r, { Th.C.panel2[1], Th.C.panel2[2], Th.C.panel2[3], 0.5 }, "BACKGROUND"); r.bg:SetAllPoints()
        r.to = Th.Text(r, ""); r.to:SetPoint("LEFT", 6, 0); r.to:SetWidth(120)
        r.icons = {}
        for k = 1, 12 do local ic = Th.Icon(r, 18); ic:SetPoint("LEFT", 130 + (k - 1) * 20, 0); r.icons[k] = ic end
        r.money = Th.Text(r, "", Th.C.gold); r.money:SetPoint("LEFT", 372, 0); r.money:SetWidth(70)
        r.why = Th.Text(r, "", Th.C.muted); r.why:SetPoint("LEFT", 446, 0); r.why:SetWidth(150)
        r.rm = Th.Button(r, "x", 22, function() S.Remove(r.index) end, false, 18); r.rm:SetPoint("RIGHT", -4, 0)
        r.rm.tip = L["Remove this letter from the queue"]
        S.qRows[i] = r
    end
    S.qFoot = Th.Text(p, "", Th.C.muted); S.qFoot:SetPoint("TOPLEFT", 12, -374 - S.ROWS * 28 - 2); S.qFoot:SetWidth(664)
    -- F382: keep X gold here, send the rest to a character (blank: top up alts under their floor); Plan letters queues it, Send is a click
    local gy = -374 - S.ROWS * 28 - 24
    S.goldLabel = Th.Text(p, L["Keep gold"], Th.C.muted); S.goldLabel:SetPoint("TOPLEFT", 12, gy - 4)
    S.keepBox = edit(p, 90, 22, 84, gy + 1)
    S.keepBox.tip = L["Gold this character keeps (12g, 12.5). Empty: no floor"]
    S.keepTo = edit(p, 170, 22, 184, gy + 1)
    S.keepTo.tip = L["Send the rest to this character. Empty: top up alts that are under their own floor"]
    S.keepSave = Th.Button(p, L["Set"], 50, function() S.SaveGoldBoxes() end, false, 20); S.keepSave:SetPoint("TOPLEFT", 360, gy)
    S.keepSave.tip = L["Save the floor, then press Plan letters"]
    local e = S.Gold()
    S.keepBox:SetText(e and moneyText(e.keep) or ""); S.keepTo:SetText(e and e.to or "")
end
function S.SaveGoldBoxes()
    local t = S.keepBox:GetText() or ""
    if t == "" then return S.SetGold(nil) end
    local c = S.ParseMoney(t)
    if c then return S.SetGold(c, S.keepTo:GetText()) end
end
local function itemIcon(id)
    local C = _G.C_Item
    return (C and C.GetItemIconByID and pc(C.GetItemIconByID, id)) or pc(_G.GetItemIcon, id)
end
function S.RefreshQueue()
    if not S.qRows then return end
    local X, Th = ns.Transfer, ns.Theme
    local r = X and X.Rules and X.Rules() or { on = {}, roles = {} }
    for k, b in pairs(S.presetBtns) do b:SetText((r.on[k] and "[x] " or "[ ] ") .. L[S.PRESET_LABEL[k]]) end
    for k, b in pairs(S.roleBtns) do
        local key = r.roles[k]
        b:SetText(L[S.ROLE_LABEL[k]] .. ": " .. (key and X.FullName(X.Chars(), key) or L["none"]))
    end
    local q = S.Queue()
    for i, row in ipairs(S.qRows) do
        local l = q[i]
        row:SetShown(l ~= nil); row.index = i
        if l then
            row.to:SetText((l == S.cur and "> " or "") .. tostring(l.to or "?"))
            for k, ic in ipairs(row.icons) do
                local it = l.items and l.items[k]
                ic:SetShown(it ~= nil)
                if it then ic:SetItem(itemIcon(it.id)) end
            end
            row.money:SetText((num(l.money) or 0) > 0 and coin(l.money) or "")
            row.why:SetText(L[tostring(l.why or "")])
            Th.Backdrop(row, l == S.cur and Th.C.panel or Th.C.panel2, l == S.cur and Th.C.gold or Th.C.border)
        end
    end
    local n, st = S.QueueTotals()
    local bk = S.bankPlan and S.bankPlan.stacks or 0
    S.qFoot:SetText((n == 0 and L["No letters queued. Tick a rule or plan a transfer, then press Plan letters."]
        or (string.format(L["%.0f letters, %.0f stacks"], n, st) .. (n > S.ROWS and ("  " .. string.format(L["(+%.0f more)"], n - S.ROWS)) or "")))
        .. (bk > 0 and ("  " .. string.format(L["%.0f stacks wait in the bank: take them out, then Plan letters"], bk)) or ""))
end

function S.ApplySuggest()
    if not S.CodAllowed() then return end
    local s = S.CodSuggest(db().codPct or 100, db().codPost)
    S.form.mode, S.form.money, S.form.cod = "cod", 0, s.total
    S.lastSuggest = s
    S.Refresh()
end

-- typing = only the derived lines (never rewrite a box the player is typing in)
function S.Refresh(typing)
    if not S.pane then return end
    local Th, f = ns.Theme, S.form
    if not typing then
        S.painting = true
        if S.toBox:GetText() ~= f.to then S.toBox:SetText(f.to) end
        if S.subjBox:GetText() ~= f.subject then S.subjBox:SetText(f.subject) end
        if S.bodyBox:GetText() ~= f.body then S.bodyBox:SetText(f.body) end
        local m = moneyText(f.mode == "cod" and f.cod or f.money)
        if S.moneyBox:GetText() ~= m then S.moneyBox:SetText(m) end
        S.painting = nil
    end
    local att = {}
    for _, a in ipairs(S.Attached()) do att[a.slot] = a end
    for i, b in ipairs(S.slots) do
        local a = att[i]
        b.tex:SetTexture(a and (a.texture or "Interface\\Icons\\INV_Misc_QuestionMark") or nil)
        b.count:SetText(a and a.count > 1 and tostring(a.count) or "")
    end
    local codOk = S.CodAllowed()
    S.codBtn:SetEnabled(codOk); S.suggestBtn:SetEnabled(codOk)
    for _, x in ipairs({ S.suggestBtn, S.pctBox, S.pctLabel, S.postChk, S.suggestText }) do x:SetShown(codOk) end
    Th.Backdrop(S.goldBtn, f.mode == "gold" and Th.C.panel or Th.C.panel2, f.mode == "gold" and Th.C.gold or Th.C.border)
    Th.Backdrop(S.codBtn, f.mode == "cod" and Th.C.panel or Th.C.panel2, f.mode == "cod" and Th.C.gold or Th.C.border)
    S.postChk:SetText((db().codPost and "[x] " or "[ ] ") .. L["+ postage"])
    if codOk then
        local s = S.CodSuggest(db().codPct or 100, db().codPost)
        local parts = {}
        for _, l in ipairs(s.lines) do
            parts[#parts + 1] = l.unit and string.format("%.0fx %s (%s)", l.count, coin(l.unit), l.src == "guild" and L["guild"] or L["AH"])
                or string.format("%.0fx |cffff5555?|r", l.count)
        end
        S.suggestText:SetText(string.format(L["Suggested %s: %s"], coin(s.total), table.concat(parts, ", "))
            .. (s.unpriced > 0 and ("  |cffff5555" .. string.format(L["%.0f unpriced: type their price into the total"], s.unpriced) .. "|r") or ""))
    end
    S.postText:SetText(S.PostageText())
    S.warnText:SetText(S.Warning() or "")
    local ok, why = S.Check()
    if S.stopped == "failed" then ok, why = false, L["The server refused that letter. Retry, or Skip it to the end of the queue."]
    elseif S.stopped == "noanswer" then why = L["No answer from the server for that letter; check your Sent items before sending again"] end
    S.sendBtn:SetEnabled(ok); S.reasonText:SetText((ok and S.stopped ~= "noanswer") and "" or (why or ""))
    local q = S.Queue()
    local pos
    for i, l in ipairs(q) do if l == S.cur then pos = i end end
    S.sendBtn:SetText(pos and string.format(L["Send (%.0f of %.0f)"], pos, #q) or L["Send"])
    S.retryBtn:SetShown(S.stopped ~= nil); S.skipBtn:SetShown(S.stopped ~= nil)
    S.RefreshQueue()
end

---------------------------------------------------------------- John tools (F300): reads only; sending is the player's click
local Tl = ns.Tools
if Tl and Tl.Register then
    Tl.Register("mail.postage", { kind = "read", desc = "Postage of the letter on the Send tab and its attachment count", returns = "{ postage (copper), items }",
        run = function() return { postage = S.Postage(), items = #S.Attached() } end })
    Tl.Register("mail.cod_suggest", { kind = "read", desc = "Suggested COD for the attached items (guild or AH price x count x pct)",
        args = { pct = { type = "number", min = 1, max = 1000 }, postage = { type = "boolean" } }, returns = "{ total (copper), unpriced, items }",
        run = function(a) local s = S.CodSuggest(a.pct or db().codPct or 100, a.postage); return { total = s.total, unpriced = s.unpriced, items = #s.lines } end })
    -- F056: the send queue. Planning, skipping and rules are safe (they never send); Send stays the player's click, one per letter
    Tl.Register("mail.queue", { kind = "read", desc = "The send queue: letters waiting, stacks, gold letters, bank stacks still to take out, and the first 5 (stacks, why); never names or amounts",
        returns = "{ letters, stacks, goldLetters, bankStacks, stopped, list = { { stacks, why, gold } } }",
        run = function()
            local n, st = S.QueueTotals()
            local list = {}
            local goldN = 0
            for i, l in ipairs(S.Queue()) do
                if l.gold then goldN = goldN + 1 end
                if i <= 5 then list[#list + 1] = { stacks = #(l.items or {}), why = l.why, gold = l.gold or nil } end -- no recipient: alt names never leave the machine
            end
            return { letters = n, stacks = st, goldLetters = goldN, bankStacks = S.bankPlan and S.bankPlan.stacks or 0, stopped = S.stopped, list = list }
        end })
    Tl.Register("mail.queue_plan", { kind = "action", desc = "Plan letters from Transfer jobs and the mail rules into the send queue (at an open mailbox); never sends",
        returns = "{ letters }", run = function() return { letters = S.Plan() } end })
    Tl.Register("mail.queue_skip", { kind = "action", desc = "Move the first queued letter to the end of the send queue", returns = "{ letters }",
        run = function() S.Skip(); return { letters = #S.Queue() } end })
    -- F382: this character's gold floor (keep X, send the rest to `to`, or top up alts under their floor). A setting, not a send.
    Tl.Register("mail.gold_keep", { kind = "action", desc = "Set how much gold this character keeps; the rest is offered as gold letters in the send queue (to a character, or as top-ups for alts under their floor). Pass clear to remove the floor",
        args = { gold = { type = "number", min = 0, max = 1000000 }, to = { type = "string", max = 40 }, clear = { type = "boolean" } }, returns = "{ ok }",
        run = function(a)
            if a.clear then return { ok = S.SetGold(nil) and true or false } end
            if a.gold == nil then error("gold: required", 0) end
            local ok, why = S.SetGold(a.gold * 10000, a.to, true)
            if not ok then error(why or "refused", 0) end
            return { ok = true }
        end })
    Tl.Register("mail.rules", { kind = "read", desc = "Mail routing rules: presets on/off and the role alts (bank, AH, disenchanter)", returns = "{ on, roles }",
        run = function() local X = ns.Transfer; local r = X and X.Rules() or { on = {}, roles = {} }; return { on = r.on, roles = r.roles } end })
    Tl.Register("mail.preset_set", { kind = "action", desc = "Turn a mail routing preset on or off",
        args = { preset = { type = "enum", values = { "crafter", "boe", "recipes", "marked" }, req = true }, on = { type = "boolean", req = true } },
        returns = "{ preset, on }",
        run = function(a) local r = ns.Transfer.Rules(); r.on[a.preset] = a.on and true or nil; if S.Refresh then pc(S.Refresh) end; return { preset = a.preset, on = a.on } end })
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "MAIL_SEND_SUCCESS", "MAIL_FAILED", "MAIL_LOCK_SEND_ITEMS", "MAIL_UNLOCK_SEND_ITEMS", "MAIL_SEND_INFO_UPDATE", "MAIL_CLOSED",
            "SEND_MAIL_MONEY_CHANGED", "SEND_MAIL_COD_CHANGED", "PLAYER_MONEY" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(S.OnEvent, e) end)
    end)
end
return S
