-- Fake mail client for the mail window tests and the UI review (F309): a stand-in MailFrame (its OnHide ends the session like the
-- client's), the inbox (letters), the 12 send slots, postage, COD, and the calls the addon makes. Install after W.install + Mock.client.
-- st = MF.install(W, opts) -> state: st.letters = { { sender, subject, money, cod, days, items = { { id, count, name } }, body, gm } },
-- st.send = { [slot] = { id, count, name } }, st.calls = { "SendMail:Bo:...", ... }, st.rate = postage per letter (30c) and per item.
local MF = {}

function MF.install(W, opts)
    opts = opts or {}
    local g = _G
    local st = { letters = opts.letters or {}, send = {}, calls = {}, rate = 30, money = 0, codSet = 0, sendShowing = false, tab = 1, codOn = opts.cod ~= false, noInfo = opts.noInfo }
    local function call(s) st.calls[#st.calls + 1] = s end
    st.call = call
    local mf = W.CreateFrame("Frame", "MailFrame", g.UIParent)
    mf:SetSize(384, 512); mf:SetPoint("TOPLEFT", 16, -116); mf:Hide()
    local bg = mf:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.3, 0.25, 0.18, 1)
    local t = mf:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"); t:SetPoint("CENTER"); t:SetText("Blizzard's mailbox (stand-in)")
    st.hides = 0
    local hide = mf.Hide
    function mf.Hide(self, ...) st.hides = st.hides + 1; return hide(self, ...) end
    -- opening and closing: MAIL_SHOW then the frame shows; CloseMail -> MAIL_CLOSED -> the frame hides (Blizzard's own path)
    function st.open() W.Fire("MAIL_SHOW"); mf:Show(); W.Fire("MAIL_INBOX_UPDATE") end
    g.CloseMail = function() call("CloseMail"); W.Fire("MAIL_CLOSED"); hide(mf) end
    g.MailFrameTab_OnClick = function(_, tab) call("Tab:" .. tostring(tab)); st.tab = tab; st.sendShowing = tab == 2 end
    g.SetSendMailShowing = function(v) st.sendShowing = v and true or false end

    local function L(i) return st.letters[i] end
    g.GetInboxNumItems = function() return #st.letters, #st.letters + (st.waiting or 0) end
    g.GetInboxHeaderInfo = function(i)
        local m = L(i)
        if not m then return nil end
        local n = 0
        for _ in pairs(m.items or {}) do n = n + 1 end
        return nil, 134400, m.sender, m.subject, m.money or 0, m.cod or 0, m.days or 30, n > 0 and n or nil, m.read or false, false, true, true, m.gm or false
    end
    g.GetInboxItem = function(i, a) local it = L(i) and L(i).items and L(i).items[a]; if it then return it[3] or ("Item " .. it[1]), it[1], 134400, it[2], 2, true end end
    g.GetInboxItemLink = function(i, a) local it = L(i) and L(i).items and L(i).items[a]; if it then return "|cff1eff00|Hitem:" .. it[1] .. "::::::::60|h[" .. (it[3] or ("Item " .. it[1])) .. "]|h|r" end end
    g.GetInboxText = function(i) local m = L(i); if m then m.read = true; return m.body or "" end end
    g.GetInboxInvoiceInfo = function() return nil end
    g.InboxItemCanDelete = function(i) local m = L(i); return m and not m.items and (m.money or 0) == 0 end
    g.ATTACHMENTS_MAX_RECEIVE, g.ATTACHMENTS_MAX_SEND = 16, 12
    local function done() W.Fire("MAIL_SUCCESS"); W.Fire("MAIL_INBOX_UPDATE") end
    g.TakeInboxMoney = function(i) call("TakeInboxMoney:" .. i); local m = L(i); if m then m.money = 0 end; done() end
    g.TakeInboxItem = function(i, a) call("TakeInboxItem:" .. i .. ":" .. a); local m = L(i); if m and m.items then m.items[a] = nil; m.cod = 0; if next(m.items) == nil then m.items = nil end end; done() end
    g.AutoLootMailItem = function(i) call("AutoLootMailItem:" .. i); local m = L(i); if m then m.items, m.money = nil, 0 end; done() end
    g.ReturnInboxItem = function(i) call("ReturnInboxItem:" .. i); table.remove(st.letters, i); W.Fire("MAIL_INBOX_UPDATE") end
    g.DeleteInboxItem = function(i) call("DeleteInboxItem:" .. i); table.remove(st.letters, i); W.Fire("MAIL_INBOX_UPDATE") end

    g.GetSendMailItem = function(s) local it = st.send[s]; if it then return it[3] or ("Item " .. it[1]), it[1], 134400, it[2], 2 end end
    g.GetSendMailItemLink = function(s) local it = st.send[s]; if it then return "|cff1eff00|Hitem:" .. it[1] .. "::::::::60|h[" .. (it[3] or ("Item " .. it[1])) .. "]|h|r" end end
    function st.attach(slot, id, count, name) st.send[slot] = { id, count or 1, name }; W.Fire("MAIL_SEND_INFO_UPDATE") end
    g.ClickSendMailItemButton = function(s) call("ClickSendMailItemButton:" .. s) end
    g.GetSendMailPrice = function()
        local n = 0
        for _ in pairs(st.send) do n = n + 1 end
        return st.rate * math.max(1, n) + st.money
    end
    g.GetSendMailMoney, g.GetSendMailCOD = function() return st.money end, function() return st.codSet end
    g.SetSendMailMoney = function(c) st.money = c; call("SetSendMailMoney:" .. c) end
    g.SetSendMailCOD = function(c) st.codSet = c; call("SetSendMailCOD:" .. c) end
    g.ClearSendMail = function() call("ClearSendMail"); st.send = {}; W.Fire("MAIL_SEND_INFO_UPDATE") end
    g.SendMail = function(to, subject, body) call("SendMail:" .. tostring(to) .. ":" .. tostring(subject) .. ":" .. tostring(body)) end
    function st.sent()
        for _, a in pairs(st.send) do if a.b and st.bags then st.bags[a.b][a.s] = nil end end
        st.send, st.money, st.codSet = {}, 0, 0; W.Fire("MAIL_SEND_SUCCESS")
    end
    -- F056: opts.bags = { [bag] = { [slot] = { id, count, opts } } } gives the send queue real bag slots and a cursor: a pick-up holds
    -- the stack, ClickSendMailItemButton puts it in that send slot (st.noInfo: no MAIL_SEND_INFO_UPDATE after it), a sent letter takes
    -- its stacks out of the bags.
    if opts.bags then
        st.bags = opts.bags
        local CC = g.C_Container or {}
        g.C_Container = CC
        CC.GetContainerNumSlots = function(b) return st.bags[b] and 16 or 0 end
        CC.GetContainerItemInfo = function(b, s)
            local it = st.bags[b] and st.bags[b][s]
            if it then return { itemID = it[1], stackCount = it[2] or 1, isLocked = it.locked or false, isBound = it.bound or false, quality = it.q or 1,
                hyperlink = "|cffffffff|Hitem:" .. it[1] .. "::::::::60|h[Item " .. it[1] .. "]|h|r", iconFileID = 134400 } end
        end
        CC.GetContainerItemID = function(b, s) local it = st.bags[b] and st.bags[b][s]; return it and it[1] end
        CC.PickupContainerItem = function(b, s)
            call("Pickup:" .. b .. ":" .. s)
            local it = st.bags[b] and st.bags[b][s]
            if st.cursor then st.cursor = nil elseif it and not it.locked then st.cursor = { b = b, s = s, it = it } end
        end
        g.GetCursorInfo = function() if st.cursor then return "item", st.cursor.it[1] end end
        g.ClearCursor = function() st.cursor = nil end
        g.ClickSendMailItemButton = function(s)
            call("ClickSendMailItemButton:" .. s)
            local c = st.cursor
            if c and not st.send[s] and not st.jam then
                st.cursor = nil; c.it.locked = true
                st.send[s] = { c.it[1], c.it[2] or 1, nil, b = c.b, s = c.s }
                if not st.noInfo then W.Fire("MAIL_SEND_INFO_UPDATE") end
            end
        end
    end
    g.C_Mail = { IsCODEnabled = function() return st.codOn end, IsCommandPending = function() return false end, CanCheckInbox = function() return true, 0 end, HasInboxMoney = function(i) return (L(i) and L(i).money or 0) > 0 end }
    return st
end

return MF
