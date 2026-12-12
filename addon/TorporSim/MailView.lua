-- TorporSim: the mail window (F309). Spec: wow-forever-cleanroom/specs/mail-window.md. One mail window, ours: Inbox | Send tabs and
-- a Ledger line. Blizzard's MailFrame owns the mail session and its hide path calls CloseMail, so it is never hidden: the swap helper
-- (Swap.lua F306, "cover" mode) fades it to alpha 0 and puts a mouse shield over it from its own OnShow hook, and our window sits on
-- top (strata HIGH, under StaticPopup's DIALOG so the game's COD popup still shows), anchored to MailFrame so the panel manager moves
-- both. Our Close calls CloseMail(); Escape reaches MailFrame as a UI panel. Never in UISpecialFrames. Our Send tab flips Blizzard's
-- hidden tab (MailFrameTab_OnClick) so the client attaches items. Steps aside (Blizzard's window this visit) in gamepad mode or when
-- another addon already replaced the mailbox. Orders' COD list and Mailbox.lua's Collect bar dock inside; Transfer's "Prepare mail"
-- is on the Send tab (MailSend.lua). Inbox engine (reader, kinds, collect, select mode, cap wait, stranger gold): Mailbox.lua F363.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local V = { KEY = "mail", docks = {}, panes = {}, open = false }
ns.MailView = V
V.W, V.H, V.ROWS, V.ROW_H, V.ARM_SEC = 720, 660, 15, 34, 5

local function pc(f, ...) if type(f) ~= "function" then return nil end local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2) end end
local function num(v) return tonumber(v) end
local function coin(c) local T = ns.Theme; return T and T.Coin and T.Coin(c) or (tostring(c) .. "c") end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.mail) ~= "table" then d.mail = {} end
    return d.mail
end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function now() return num(pc(_G.GetTime)) or os.clock() end

---------------------------------------------------------------- the inbox: Mailbox.lua's one reader (F363)
-- -> { { i, key, sender, subject, money, hidden, cod, days, items, read, gm, canReply, kind, held, ... } }; secret money is hidden
function V.Letters() local MB = ns.Mailbox; return MB and MB.Letters() or {} end
-- ls: the letters already read this paint (optional)
function V.Counts(ls)
    local shown, total = pc(_G.GetInboxNumItems)
    local c = { letters = num(shown) or 0, waiting = math.max(0, (num(total) or 0) - (num(shown) or 0)), cod = 0, gold = 0 }
    for _, m in ipairs(ls or V.Letters()) do
        if m.cod > 0 then c.cod = c.cod + 1 end
        c.gold = c.gold + m.money
    end
    return c
end
local function letter(i, ls) for _, m in ipairs(ls or V.Letters()) do if m.i == i then return m end end end
-- days left ticks down between clicks: the expiry rounded to the hour (mail-inbox.md 1)
local function sig(m) return m and (m.sender .. "|" .. m.subject .. "|" .. math.floor(m.days * 24 + 0.5)) or "" end

-- two clicks within ARM_SEC on the same letter (and attachment) do it; the first only arms. -> true when this click may act
local function armed(kind, i, a)
    local key = kind .. ":" .. sig(letter(i)) .. ":" .. tostring(a or 0)
    if V.arm and V.arm.key == key and now() - V.arm.t <= V.ARM_SEC then V.arm = nil; return true end
    V.arm = { key = key, t = now(), kind = kind, i = i, a = a }
    if V.Paint then pc(V.Paint) end
    return false
end
function V.Armed(kind, i, a)
    local A = V.arm
    return A and A.kind == kind and A.i == i and (a == nil or A.a == a) and now() - A.t <= V.ARM_SEC
end

function V.Select(i)
    V.sel = i
    V.body = pc(_G.GetInboxText, i) or "" -- marks the letter read (the game does the same when you open it)
    if V.Paint then pc(V.Paint) end
end
-- one attachment; on a COD letter this pays the COD: two clicks
function V.TakeItem(i, a)
    local m = letter(i)
    if not m then return end
    if m.cod > 0 and not armed("cod", i, a) then return end
    pc(_G.TakeInboxItem, i, a)
end
function V.TakeMoney(i) local m = letter(i); if m and m.money > 0 and not m.held then pc(_G.TakeInboxMoney, i) end end
-- gold + every item in one click: never COD or GM letters
function V.TakeAll(i)
    local m = letter(i)
    if not m or m.cod > 0 or m.gm or m.held then return end -- held stranger gold: Take anyway on the banner (F366)
    pc(_G.AutoLootMailItem, i)
end
function V.Return(i)
    local m = letter(i)
    local MB = ns.Mailbox
    if not m or not (MB and MB.CanReturn(m)) or not armed("ret", i) then return end
    if m.held then MB.Log("returned", m) end
    pc(_G.ReturnInboxItem, i)
    if V.sel == i then V.sel = nil end
end
function V.Delete(i)
    local m = letter(i)
    if not m or not pc(_G.InboxItemCanDelete, i) or m.items > 0 or m.money > 0 or m.hidden then return end
    if not armed("del", i) then return end
    pc(_G.DeleteInboxItem, i)
    if V.sel == i then V.sel = nil end
end
function V.Reply(i)
    local m = letter(i)
    if not m then return end
    local S = ns.MailSend
    if S and S.Fill then S.Fill({ to = m.sender, subject = (m.subject:match("^RE: ") and m.subject or ("RE: " .. m.subject)), money = 0, cod = 0 }) end
end

-- "This visit: +1g 23s 45c, 3 sales" from the Ledger's mailbox visit
function V.LedgerLine()
    local v = ns.Ledger and ns.Ledger.visit
    if not v or ((v.total or 0) <= 0 and not (v.sales and #v.sales > 0)) then return "" end
    local s = string.format(L["This visit: +%s"], coin(v.total or 0))
    if v.sales and #v.sales > 0 then s = s .. ", " .. string.format(L["%.0f sales"], #v.sales) end
    return s
end

---------------------------------------------------------------- tabs, step-aside, docks
function V.ShowTab(tab)
    tab = tab == "send" and "send" or "inbox"
    V.tab = tab
    db().tab = tab
    -- Blizzard's (invisible) frame on the same tab: the client attaches items only while its send panel shows
    if type(_G.MailFrameTab_OnClick) == "function" then pc(_G.MailFrameTab_OnClick, nil, tab == "send" and 2 or 1)
    else pc(_G.SetSendMailShowing, tab == "send") end
    if V.frame then
        V.panes.inbox:SetShown(tab == "inbox"); V.panes.send:SetShown(tab == "send")
        local Th = ns.Theme
        for k, b in pairs(V.tabBtns) do Th.Backdrop(b, k == tab and Th.C.panel or Th.C.panel2, k == tab and Th.C.gold or Th.C.border) end
        if tab == "send" and ns.MailSend and ns.MailSend.FillNext then pc(ns.MailSend.FillNext) end -- F056: the first queued letter
        if tab == "send" and ns.MailBook then pc(ns.MailBook.Prefill) end -- F365: a blank To gets this character's last recipient
        if tab == "send" and ns.MailSend and ns.MailSend.Refresh then pc(ns.MailSend.Refresh) end
    end
end

-- gamepad interface on (probe P6: the CVar and C_GamePad), or another addon already faded the mailbox / TSM's mail window -> why
local OTHER = { "TradeSkillMaster" } -- ponytail: TSM replaces the mailbox by default; when its own option is off we still step aside
function V.StepAside(f)
    local GP = _G.C_GamePad
    if (GP and GP.IsEnabled and pc(GP.IsEnabled)) or pc(_G.GetCVarBool, "GamePadEnable") or pc(_G.C_CVar and _G.C_CVar.GetCVarBool, "GamePadEnable") then
        return L["Gamepad mode: using the game's mailbox"]
    end
    local a = f and f.GetAlpha and pc(f.GetAlpha, f)
    if (num(a) or 1) < 0.99 then return L["Another addon is showing the mailbox; TorporSim's mail window stays off"] end
    local A = _G.C_AddOns
    for _, n in ipairs(OTHER) do
        if A and A.IsAddOnLoaded and pc(A.IsAddOnLoaded, n) then return L["Another addon is showing the mailbox; TorporSim's mail window stays off"] end
    end
end

-- move another module's frame into our window while it is open, back where it was when it closes. place(frame, host) anchors it.
local function dockIn(d)
    local f = d.frame
    if d.inside then return end
    d.orig = { parent = f:GetParent(), points = {} }
    for k = 1, (num(pc(f.GetNumPoints, f)) or 0) do d.orig.points[k] = { f:GetPoint(k) } end
    d.host = V.panes[d.pane] or V.frame
    f:SetParent(d.host); f:ClearAllPoints(); pc(d.place, f, d.host)
    d.inside = true
end
local function dockOut(d)
    if not d.inside then return end
    local f, o = d.frame, d.orig
    f:SetParent(o.parent); f:ClearAllPoints()
    for _, p in ipairs(o.points) do pc(f.SetPoint, f, unpack(p)) end
    d.inside = false
end
function V.Dock(key, frame, place, pane)
    if type(frame) ~= "table" then return end
    local d = V.docks[key]
    if d and d.inside then dockOut(d) end
    d = { frame = frame, place = place, pane = pane }
    V.docks[key] = d
    if V.open and V.frame then pc(dockIn, d) end
end

---------------------------------------------------------------- the window
local function letterRow(parent)
    local Th = ns.Theme
    local r = _G.CreateFrame("Button", nil, parent)
    r:SetHeight(V.ROW_H)
    r.bg = Th.Fill(r, { 1, 1, 1, 0.08 }, "BACKGROUND"); r.bg:SetAllPoints(); r.bg:Hide()
    local hl = Th.Fill(r, { 1, 1, 1, 0.05 }, "HIGHLIGHT"); hl:SetAllPoints()
    r.icon = Th.Icon(r, 24); r.icon:SetPoint("LEFT", 4, 0)
    r.who = Th.Text(r, "", nil, true); r.who:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 1); r.who:SetWidth(150); r.who:SetWordWrap(false)
    r.subj = Th.Text(r, "", Th.C.muted); r.subj:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, -1); r.subj:SetWidth(170); r.subj:SetWordWrap(false)
    r.chip = Th.Text(r, ""); r.chip:SetPoint("TOPRIGHT", -6, -4); r.chip:SetJustifyH("RIGHT"); r.chip:SetWidth(100)
    r.days = Th.Text(r, ""); r.days:SetPoint("BOTTOMRIGHT", -6, 4); r.days:SetJustifyH("RIGHT"); r.days:SetWidth(100)
    -- select mode (F363): a tick box over the icon; a click ticks instead of opening
    r.box = r:CreateTexture(nil, "OVERLAY"); r.box:SetSize(22, 22); r.box:SetPoint("CENTER", r.icon, "CENTER"); r.box:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
    r.tick = r:CreateTexture(nil, "OVERLAY", nil, 1); r.tick:SetSize(22, 22); r.tick:SetPoint("CENTER", r.icon, "CENTER"); r.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    r.box:Hide(); r.tick:Hide()
    r:SetScript("OnClick", function(self)
        local MB = ns.Mailbox
        if MB and MB.selectMode and self.key then MB.Toggle(self.key) elseif self.i then V.Select(self.i) end
    end)
    return r
end
local function daysText(d)
    local s = d >= 1 and string.format(L["%.0f d left"], math.floor(d)) or string.format(L["%.0f h left"], math.max(1, math.floor(d * 24)))
    if d < 1 then return "|cffff5555" .. s .. "|r" elseif d < 3 then return "|cffffb030" .. s .. "|r" end
    return s
end

function V.Build()
    if V.frame then return V.frame end
    local Th = ns.Theme
    local f = _G.CreateFrame("Frame", "TorporSimMailFrame", _G.UIParent, "BackdropTemplate")
    f:SetSize(V.W, V.H); f:SetFrameStrata("HIGH"); f:EnableMouse(true); f:Hide()
    Th.Backdrop(f, Th.C.bg, Th.C.border)
    f.title = Th.Heading(f, L["Mailbox"], 16); f.title:SetPoint("TOPLEFT", 12, -10)
    f.sub = Th.Text(f, "", Th.C.muted); f.sub:SetPoint("TOPLEFT", 12, -32); f.sub:SetWidth(420); f.sub:SetWordWrap(false)
    f.close = Th.Button(f, "X", 24, function() V.Close() end, false, 22); f.close:SetPoint("TOPRIGHT", -8, -8)
    f.close.tip = L["Close the mailbox"]
    V.switchBtn = Th.Button(f, L["Blizzard window"], 120, function() if ns.Swap then ns.Swap.Switch(V.KEY) end end, false, 22)
    V.switchBtn:SetPoint("RIGHT", f.close, "LEFT", -6, 0)
    V.switchBtn.tip = L["Show the game's mailbox for this visit (Settings > Windows to keep it)"]
    f.gold = Th.Text(f, "", nil, true); f.gold:SetPoint("RIGHT", V.switchBtn, "LEFT", -12, 0); f.gold:SetJustifyH("RIGHT")
    V.tabBtns = {}
    local x = 12
    for _, t in ipairs({ { "inbox", L["Inbox"] }, { "send", L["Send"] } }) do
        local b = Th.Button(f, t[2], 90, function() V.ShowTab(t[1]) end, false, 24)
        b:SetPoint("TOPLEFT", x, -52); x = x + 94
        V.tabBtns[t[1]] = b
    end
    local function pane()
        local p = _G.CreateFrame("Frame", nil, f)
        p:SetPoint("TOPLEFT", 0, -82); p:SetPoint("BOTTOMRIGHT", 0, 28)
        return p
    end
    -- Inbox: letters left, the open letter right
    local ib = pane()
    V.panes.inbox = ib
    ib.head = Th.Text(ib, "", Th.C.muted); ib.head:SetPoint("TOPLEFT", 12, -4)
    V.rows = {}
    for k = 1, V.ROWS do
        local r = letterRow(ib)
        r:SetPoint("TOPLEFT", 8, -22 - (k - 1) * V.ROW_H); r:SetWidth(300)
        V.rows[k] = r
    end
    V.off = 0
    ib:EnableMouseWheel(true)
    ib:SetScript("OnMouseWheel", function(_, d) V.off = math.max(0, V.off - d * 3); V.Paint() end)
    local dt = _G.CreateFrame("Frame", nil, ib, "BackdropTemplate")
    dt:SetPoint("TOPLEFT", 318, -4); dt:SetPoint("BOTTOMRIGHT", -8, 4)
    Th.Backdrop(dt, Th.C.panel, Th.C.border)
    V.detail = dt
    dt.from = Th.Text(dt, "", nil, true); dt.from:SetPoint("TOPLEFT", 10, -10); dt.from:SetWidth(370); dt.from:SetWordWrap(false)
    dt.subj = Th.Text(dt, "", Th.C.gold); dt.subj:SetPoint("TOPLEFT", 10, -28); dt.subj:SetWidth(370); dt.subj:SetWordWrap(false)
    dt.body = Th.Text(dt, ""); dt.body:SetPoint("TOPLEFT", 10, -50); dt.body:SetWidth(366); dt.body:SetHeight(64); dt.body:SetJustifyV("TOP")
    dt.money = Th.Text(dt, ""); dt.money:SetPoint("TOPLEFT", 10, -120)
    dt.att = {}
    for a = 1, 16 do
        local b = _G.CreateFrame("Button", nil, dt, "BackdropTemplate")
        b:SetSize(36, 36); b:SetPoint("TOPLEFT", 10 + ((a - 1) % 8) * 42, -138 - math.floor((a - 1) / 8) * 42)
        Th.Backdrop(b, Th.C.bg, Th.C.border)
        b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetPoint("TOPLEFT", 2, -2); b.tex:SetPoint("BOTTOMRIGHT", -2, 2)
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); b.count:SetPoint("BOTTOMRIGHT", -2, 2)
        b:SetScript("OnClick", function() if V.sel then V.TakeItem(V.sel, a) end end)
        b:SetScript("OnEnter", function(self)
            local GT, link = _G.GameTooltip, V.sel and pc(_G.GetInboxItemLink, V.sel, a)
            if not (GT and link) then return end
            GT:SetOwner(self, "ANCHOR_RIGHT"); pc(GT.SetHyperlink, GT, link)
            local m = letter(V.sel)
            if m and m.cod > 0 then GT:AddLine(string.format(L["COD: taking it pays %s (click twice)"], ns.Theme.Coin(m.cod)), 1, 0.4, 0.4, true) end
            GT:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        dt.att[a] = b
    end
    local by = -226
    dt.takeAll = Th.Button(dt, L["Take all"], 84, function() if V.sel then V.TakeAll(V.sel) end end, true, 22); dt.takeAll:SetPoint("TOPLEFT", 10, by)
    dt.takeGold = Th.Button(dt, L["Take gold"], 84, function() if V.sel then V.TakeMoney(V.sel) end end, false, 22); dt.takeGold:SetPoint("LEFT", dt.takeAll, "RIGHT", 4, 0)
    dt.reply = Th.Button(dt, L["Reply"], 60, function() if V.sel then V.Reply(V.sel) end end, false, 22); dt.reply:SetPoint("LEFT", dt.takeGold, "RIGHT", 4, 0)
    dt.ret = Th.Button(dt, L["Return"], 66, function() if V.sel then V.Return(V.sel) end end, false, 22); dt.ret:SetPoint("LEFT", dt.reply, "RIGHT", 4, 0)
    dt.del = Th.Button(dt, L["Delete"], 60, function() if V.sel then V.Delete(V.sel) end end, false, 22); dt.del:SetPoint("LEFT", dt.ret, "RIGHT", 4, 0)
    dt.hint = Th.Text(dt, "", Th.C.muted); dt.hint:SetPoint("TOPLEFT", 10, by - 28); dt.hint:SetWidth(366)
    -- Send
    local sp = pane()
    V.panes.send = sp
    if ns.MailSend and ns.MailSend.Build then ns.MailSend.Build(sp) end
    f.ledger = Th.Text(f, "", Th.C.gold); f.ledger:SetPoint("BOTTOMRIGHT", -12, 8); f.ledger:SetJustifyH("RIGHT")
    f.ledgerBtn = _G.CreateFrame("Button", nil, f); f.ledgerBtn:SetAllPoints(f.ledger)
    f.ledgerBtn:SetScript("OnClick", function() local U = ns.UI; if U and U.Open then pc(U.Open, "ledger") end end)
    V.frame = f
    return f
end

function V.Paint()
    local f = V.frame
    if not (f and V.open) then return end
    local Th = ns.Theme
    local ls = V.Letters() -- one inbox read per paint
    local c = V.Counts(ls)
    local who = pc(_G.UnitName, "player") or ""
    f.sub:SetText(c.waiting > 0 and string.format(L["%s - %.0f of %.0f letters (%.0f more on the server)"], who, c.letters, c.letters + c.waiting, c.waiting)
        or string.format(L["%s - %.0f letters"], who, c.letters))
    f.gold:SetText(coin(num(pc(_G.GetMoney)) or 0))
    f.ledger:SetText(V.LedgerLine())
    V.off = math.max(0, math.min(V.off, #ls - V.ROWS))
    V.panes.inbox.head:SetText(#ls == 0 and L["No mail."] or string.format(L["%.0f letters"], #ls))
    for k, r in ipairs(V.rows) do
        local m = ls[V.off + k]
        r.i, r.key = m and m.i, m and m.key
        local MB = ns.Mailbox
        local sel = MB and MB.selectMode
        r.box:SetShown(m and sel and true or false); r.tick:SetShown(m and sel and MB.sel[m.key] and true or false)
        if m then
            r.icon:SetItem((m.items > 0 and select(3, pc(_G.GetInboxItem, m.i, 1))) or (m.money > 0 and "Interface\\Icons\\INV_Misc_Coin_01") or "Interface\\Icons\\INV_Letter_15")
            r.who:SetText(m.sender); r.subj:SetText(m.subject)
            local chip = {}
            if m.cod > 0 then chip[#chip + 1] = "|cffff5555" .. L["COD"] .. "|r " .. Th.CoinShort(m.cod)
            elseif m.money > 0 then chip[#chip + 1] = Th.CoinShort(m.money) end
            if m.items > 0 then chip[#chip + 1] = string.format(L["%.0f items"], m.items) end
            if m.held then chip[#chip + 1] = "|cffff5555" .. L["Held"] .. "|r" end -- F366: stranger gold, never collected
            r.chip:SetText(table.concat(chip, " "))
            r.days:SetText(daysText(m.days))
            r.bg:SetShown(V.sel == m.i or (sel and MB.sel[m.key]) and true or false)
            r:Show()
        else r:Hide() end
    end
    -- the open letter
    local dt, m = V.detail, V.sel and letter(V.sel, ls)
    for _, x in ipairs({ dt.takeAll, dt.takeGold, dt.reply, dt.ret, dt.del }) do x:SetShown(m ~= nil) end
    if not m then
        V.sel = nil
        dt.from:SetText(#ls > 0 and L["Pick a letter on the left."]
            or c.waiting > 0 and string.format(L["%.0f letters are on the server: they arrive in under a minute"], c.waiting) or L["No mail here."]); dt.subj:SetText(""); dt.body:SetText(""); dt.money:SetText(""); dt.hint:SetText("")
        for _, b in ipairs(dt.att) do b:Hide() end
        return
    end
    dt.from:SetText(string.format(L["From %s"], m.sender) .. "  " .. daysText(m.days))
    dt.subj:SetText(m.subject)
    dt.body:SetText(V.body or "")
    dt.money:SetText(m.cod > 0 and ("|cffff5555" .. string.format(L["COD %s: taking an item pays it"], coin(m.cod)) .. "|r")
        or m.money > 0 and string.format(L["Gold: %s"], coin(m.money)) or "")
    for a, b in ipairs(dt.att) do
        local name, _, tex, count = pc(_G.GetInboxItem, m.i, a)
        if name then
            b.tex:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark"); b.count:SetText((num(count) or 1) > 1 and tostring(count) or ""); b:Show()
            Th.Backdrop(b, Th.C.bg, V.Armed("cod", m.i, a) and Th.C.red or Th.C.border)
        else b:Hide() end
    end
    dt.takeAll:SetEnabled(m.cod == 0 and not m.gm and not m.held and (m.items > 0 or m.money > 0))
    dt.takeGold:SetEnabled(m.money > 0 and not m.held)
    dt.reply:SetEnabled(m.canReply and not m.gm and true or false)
    dt.ret:SetEnabled(ns.Mailbox and ns.Mailbox.CanReturn(m) and true or false)
    dt.ret:SetText(V.Armed("ret", m.i) and L["Sure?"] or L["Return"])
    local canDel = pc(_G.InboxItemCanDelete, m.i) and m.items == 0 and m.money == 0 and not m.hidden
    dt.del:SetEnabled(canDel and true or false)
    dt.del:SetText(V.Armed("del", m.i) and L["Sure?"] or L["Delete"])
    dt.hint:SetText(m.held and L["Gold from someone you don't know: held. Use Return, Trust or Take anyway below."] or m.cod > 0 and (V.Armed("cod", m.i) and L["Click the item again to pay the COD."] or L["COD letter: click an item twice to pay and take it."])
        or L["Click an item to take it."])
end

function V.Show(mf)
    local f = V.Build()
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", mf or _G.MailFrame or _G.UIParent, "TOPLEFT", 0, 0)
    f:SetFrameLevel(math.min(10000, ((mf and num(pc(mf.GetFrameLevel, mf))) or 1) + 210))
    V.open = true
    f:Show()
    for _, d in pairs(V.docks) do pc(dockIn, d) end
    V.ShowTab(db().tab or "inbox")
    V.Paint()
end
function V.Hide()
    V.open, V.arm = false, nil
    for _, d in pairs(V.docks) do pc(dockOut, d) end
    if V.frame then V.frame:Hide() end
end
-- end the mail session the way the game does; Blizzard's hide path then hides MailFrame and our window with it
function V.Close() pc(_G.CloseMail) end

function V.OnEvent(e)
    if e == "MAIL_CLOSED" then
        if V.open then if ns.Swap then pc(ns.Swap.Restore, V.KEY) end; V.Hide() end
        V.sel, V.body = nil, nil
        return
    end
    if V.open then V.Paint() end
end

if ns.Swap and ns.Swap.Register then
    ns.Swap.Register(V.KEY, { frame = "MailFrame", label = "mailbox", mode = "cover",
        show = function(mf) V.Show(mf) end, hide = function() V.Hide() end, stepAside = function(mf) return V.StepAside(mf) end,
        tip = L["Gamepad mode always uses the game's mailbox. While ours is on, buttons other addons add to the game's mailbox are hidden."] })
end

---------------------------------------------------------------- John tools (F300): counts only (no sender names), the tab, the switch
local Tl = ns.Tools
if Tl and Tl.Register then
    Tl.Register("mail.status", { kind = "read", desc = "Is the mailbox open; letters shown and waiting, COD letters, gold in the letters (copper), tab",
        returns = "{ open, letters, waiting, cod, gold, tab }",
        run = function()
            if not V.open then return { open = false } end
            local c = V.Counts()
            return { open = true, letters = c.letters, waiting = c.waiting, cod = c.cod, gold = c.gold, tab = V.tab }
        end })
    Tl.Register("mail.show_tab", { kind = "action", desc = "Show the mail window's Inbox or Send tab (mailbox open)",
        args = { tab = { type = "enum", values = { "inbox", "send" }, req = true } }, returns = "true | false",
        run = function(a) if not V.open then return false end; V.ShowTab(a.tab); return true end })
    Tl.Register("mail.switch_window", { kind = "action", desc = "Switch between TorporSim's and the game's mailbox for this visit",
        returns = "true", run = function() if ns.Swap then ns.Swap.Switch(V.KEY) end; return true end })
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "MAIL_SUCCESS", "MAIL_FAILED", "PLAYER_MONEY", "UPDATE_PENDING_MAIL" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(V.OnEvent, e) end)
    end)
end
return V
