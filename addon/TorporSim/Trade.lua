-- TorporSim: TradeHelper (4.20, F064; clean room, no spec file: the inventory row and the stranger-gold idea of spec mail-inbox.md s5).
-- While a trade window is open: both sides are valued (AH price from Market.lua, the vendor price when the AH has none), and the
-- trade is checked before you accept:
--   underpay      you give more than ~1.25x what you get (both sides fully priced);
--   stranger gold they offer gold and are not your character, friend, guild member or trusted (the mail hold's trust list);
--   deal          a loaded guild deal (Load Guild Deal, from an order's claims by this partner) says: other items, or you pay more.
-- Any flag locks Accept: our own frame covers the Blizzard Accept button (the Blizzard frame is never hidden, replaced or hooked
-- by a replacement) and needs two clicks within 5 s (first "Check", then "Accept anyway"); the next offer change locks it again.
-- AcceptTrade is never called here: it stays the player's click. A finished trade (both accepted + the client's "Trade complete"
-- line) becomes one local row in TorporSimDB.ledger.trades (names stay on this machine; the money itself is booked by Ledger.lua).
-- Setting tradeGuard (on) turns the guard off. John tools: trade.value, trade.recent, trade.deal (no names leave the machine).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local X = {}
ns.Trade = X

local NS = ns.NoSecret or function(v) return v end
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(NS(v)); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.GetTime)) or os.time() end
local function stamp() return num(pc(_G.time)) or os.time() end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function opt(k) local S = ns.Settings; local v = S and S.Get and S.Get(k); if v == nil then return true end return v == true end
X.SLOTS, X.UNDER, X.ARM, X.ROWS_MAX, X.MIN_VALUE = 6, 0.8, 5, 200, 100 -- 7th slot (will not be traded) is not valued

---------------------------------------------------------------- names: own characters, friends, guild, trusted
local function low(s) return type(s) == "string" and s:lower() or "" end
local function bare(s) return (low(s):gsub("%-[^%-%s]*$", "")) end
local function same(a, b)
    a, b = bare(a), bare(b)
    if a == "" or b == "" then return false end
    if a == b or a:gsub("%-", " ") == b or b:gsub("%-", " ") == a then return true end
    local fa, fb = a:match("^%S+"), b:match("^%S+")
    return fa == fb and (fa == a or fb == b)
end
local function isOwn(name)
    local G = ns.Ledger
    if G and G.IsOwn and pc(G.IsOwn, name) then return true end
    local chars = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}
    for k, e in pairs(chars) do
        local n = type(e) == "table" and e.name and (e.surname and (e.name .. " " .. e.surname) or e.name) or tostring(k):match("^(.-)%-[^%-]*$")
        if n and same(name, n) then return true end
    end
    return false
end
local function isKnown(name)
    local d = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    local trust = type(d.mail) == "table" and type(d.mail.trust) == "table" and d.mail.trust or {}
    if trust[low(name)] or trust[bare(name)] then return true end
    local F = _G.C_FriendList
    for i = 1, (F and num(pc(F.GetNumFriends))) or 0 do
        local f = pc(F.GetFriendInfoByIndex, i)
        if type(f) == "table" and type(f.name) == "string" and same(name, f.name) then return true end
    end
    for i = 1, math.min(num(pc(_G.GetNumGuildMembers)) or 0, 1000) do
        local n = NS(pc(_G.GetGuildRosterInfo, i))
        if type(n) == "string" and same(name, n) then return true end
    end
    return false
end

---------------------------------------------------------------- reading the window
local function idOf(link) link = NS(link); return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function count(infoFn, i)
    local r = { pcall(infoFn, i) }
    return r[1] and num(r[4]) and math.max(1, math.floor(num(r[4]))) or 1 -- r[4]: numItems (after ok, name, texture)
end
local function readSide(linkFn, infoFn)
    local out = {}
    for i = 1, X.SLOTS do
        local id = idOf(pc(linkFn, i))
        if id then out[#out + 1] = { id = id, n = type(infoFn) == "function" and count(infoFn, i) or 1 } end
    end
    return out
end

-- -> { with, give = {{id,n}}, get = {{id,n}}, giveMoney, getMoney } of the open trade (secret values read as nothing)
function X.Read()
    local with = NS(pc(_G.UnitName, "NPC")) -- the trade window's partner is unit "NPC"
    return { with = type(with) == "string" and with or "?",
        give = readSide(_G.GetTradePlayerItemLink, _G.GetTradePlayerItemInfo), get = readSide(_G.GetTradeTargetItemLink, _G.GetTradeTargetItemInfo),
        giveMoney = num(pc(_G.GetPlayerTradeMoney)) or 0, getMoney = num(pc(_G.GetTargetTradeMoney)) or 0 }
end

---------------------------------------------------------------- valuation
-- one unit's worth in copper: the AH market value, else the vendor sell price, else nil
function X.PriceOf(id)
    local M = ns.Market
    local p = M and M.Price and num(pc(M.Price, id))
    if p and p > 0 then return p end
    local r = { pcall((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id) }
    local v = r[1] and num(r[12]) -- sell price: 11th return after the ok flag
    if v and v > 0 then return v end
    return nil
end
-- items + money -> { value (copper), unpriced = lines without a price, items = n lines }
function X.Value(items, money)
    local v, un = num(money) or 0, 0
    for _, it in ipairs(items or {}) do
        local p = X.PriceOf(it.id)
        if p then v = v + p * (it.n or 1) else un = un + 1 end
    end
    return { value = v, unpriced = un, items = #(items or {}) }
end

---------------------------------------------------------------- guild deal (Load Guild Deal)
-- the loaded orders and (4.21 P1.4) the synced crafting commissions and barter offers: what this partner claims, takes or
-- accepted. get = the items they hand over, give = the items you hand over, maxPay = the most you pay, recv = the gold you get.
function X.LoadDeal(partner)
    if type(partner) ~= "string" or partner == "" then return nil end
    local orders = type(_G.TorporSimCharDB) == "table" and type(_G.TorporSimCharDB.orders) == "table" and _G.TorporSimCharDB.orders or {}
    local me = NS(pc(_G.UnitName, "player"))
    local keys = {}
    for k in pairs(orders) do keys[#keys + 1] = k end
    table.sort(keys)
    local get, pay, found, left = {}, 0, false, {}
    for _, k in ipairs(keys) do
        local o = orders[k]
        if type(o) == "table" and type(o.lines) == "table" and type(o.claims) == "table" and not (type(me) == "string" and o.recipient and not same(me, o.recipient)) then
            for _, c in ipairs(o.claims) do
                if type(c) == "table" and same(partner, c.from) then
                    for li, l in ipairs(o.lines) do
                        if l.itemId == c.itemId then
                            local key = k .. ":" .. li
                            left[key] = left[key] or math.max(0, (num(l.qty) or 0) - (num(l.paidQty) or 0))
                            local n = math.min(num(c.qty) or 0, left[key])
                            if n > 0 then
                                left[key] = left[key] - n
                                get[c.itemId] = (get[c.itemId] or 0) + n
                                pay = pay + n * (num(l.maxCopperEach) or 0)
                                found = true
                            end
                        end
                    end
                end
            end
        end
    end
    local give, recv = {}, 0
    local O = ns.Orders
    if type(O) == "table" and type(O.CraftSynced) == "function" and type(O.MatSynced) == "function" then
        for _, r in ipairs(O.CraftSynced() or {}) do
            if r.st == "taken" or r.st == "crafted" then
                if type(r.by) == "string" and same(partner, r.by) and type(me) == "string" and same(me, r.tk) then
                    -- they ordered, I take it: I hand over the item and get the tip
                    if (num(r.i) or 0) > 0 then give[r.i] = (give[r.i] or 0) + (num(r.q) or 1) end
                    recv = recv + (num(r.tip) or 0)
                    found = true
                elseif type(r.by) == "string" and type(me) == "string" and same(me, r.by) and type(r.tk) == "string" and same(partner, r.tk) then
                    -- I ordered, they take it: I get the item and pay the tip
                    if (num(r.i) or 0) > 0 then get[r.i] = (get[r.i] or 0) + (num(r.q) or 1) end
                    pay = pay + (num(r.tip) or 0)
                    found = true
                end
            end
        end
        for _, r in ipairs(O.MatSynced() or {}) do
            if r.st == "accepted" then
                local p, q = num(r.p) or 0, num(r.q) or 1
                if type(r.by) == "string" and same(partner, r.by) and (r.acc == nil or (type(me) == "string" and same(me, r.acc))) then
                    -- they offered, I accepted: I get the item and pay price x qty; what they also want goes out of my bags
                    if (num(r.i) or 0) > 0 then get[r.i] = (get[r.i] or 0) + q end
                    pay = pay + p * q
                    for _, g in ipairs(r.gives or {}) do give[g.id] = (give[g.id] or 0) + (num(g.qty) or 1) end
                    found = true
                elseif type(r.by) == "string" and type(me) == "string" and same(me, r.by) and type(r.acc) == "string" and same(partner, r.acc) then
                    -- I offered, they accepted: I hand over the item and the gives, they pay price x qty
                    if (num(r.i) or 0) > 0 then give[r.i] = (give[r.i] or 0) + q end
                    for _, g in ipairs(r.gives or {}) do give[g.id] = (give[g.id] or 0) + (num(g.qty) or 1) end
                    recv = recv + p * q
                    found = true
                end
            end
        end
    end
    if not found then return nil end
    X.deal = { partner = partner, get = get, maxPay = pay, give = give, recv = recv }
    X.Refresh()
    return X.deal
end
function X.ClearDeal() X.deal = nil end

---------------------------------------------------------------- the verdict
local function gold(c) return string.format("%.0fg", math.floor((num(c) or 0) / 10000)) end
-- -> { give = value, get = value, flags = { {kind, text} }, lock }
function X.Judge(s)
    local give, get = X.Value(s.give, s.giveMoney), X.Value(s.get, s.getMoney)
    local flags = {}
    local own = isOwn(s.with)
    if not own then
        if give.unpriced == 0 and get.unpriced == 0 and give.value >= X.MIN_VALUE and get.value < give.value * X.UNDER then
            flags[#flags + 1] = { kind = "underpay", text = string.format(L["You give %s and get %s: that is under %.0f%% of what you give."], gold(give.value), gold(get.value), X.UNDER * 100) }
        end
        if s.getMoney > 0 and not isKnown(s.with) then
            flags[#flags + 1] = { kind = "stranger", text = string.format(L["%s offers gold and is not a friend, guild member or someone you trust."], "Non-guild") }
        end
        local d = X.deal
        if d and same(d.partner, s.with) then
            local extra
            for _, it in ipairs(s.get) do
                if (d.get[it.id] or 0) < it.n then extra = true end
            end
            -- 4.21: what the deal says each side hands over must be on that side of the window
            local missing, missingThem = false, false
            for id, n in pairs(d.give or {}) do
                local have = 0
                for _, it in ipairs(s.give) do if it.id == id then have = have + (it.n or 1) end end
                if have < n then missing = true end
            end
            for id, n in pairs(d.get or {}) do
                local have = 0
                for _, it in ipairs(s.get) do if it.id == id then have = have + (it.n or 1) end end
                if have < n then missingThem = true end
            end
            if extra or missing or missingThem then
                flags[#flags + 1] = { kind = "deal", text = L["The trade does not match the loaded guild deal."] }
            elseif s.giveMoney > d.maxPay then
                flags[#flags + 1] = { kind = "deal", text = string.format(L["You pay %s; the deal allows %s."], gold(s.giveMoney), gold(d.maxPay)) }
            elseif (d.recv or 0) > 0 and s.getMoney < d.recv then
                flags[#flags + 1] = { kind = "deal", text = string.format(L["They pay %s; the deal says %s."], gold(s.getMoney), gold(d.recv)) }
            end
        end
    end
    return { give = give, get = get, flags = flags, lock = #flags > 0 }
end

---------------------------------------------------------------- the Accept lock
X.locked, X.armedAt = false, nil
function X.Locked() return X.locked == true end
function X.Refresh()
    X.snap = X.Read()
    X.last = X.Judge(X.snap)
    X.locked = opt("tradeGuard") and X.last.lock or false
    X.armedAt = nil
    if X.UpdateUI then pc(X.UpdateUI) end
    return X.last
end
-- two clicks within ARM seconds: "armed" then true (the cover opens; the Blizzard Accept button is then the player's click)
function X.Unlock()
    if not X.locked then return true end
    local t = now()
    if X.armedAt and t - X.armedAt <= X.ARM then X.locked, X.armedAt = false, nil; if X.UpdateUI then pc(X.UpdateUI) end return true end
    X.armedAt = t
    if X.UpdateUI then pc(X.UpdateUI) end
    return "armed"
end

---------------------------------------------------------------- trade rows (local)
local function rows()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ledger) ~= "table" then d.ledger = {} end
    if type(d.ledger.trades) ~= "table" then d.ledger.trades = {} end
    return d.ledger.trades
end
function X.Rows() return rows() end
function X.AddRow(r)
    local t = rows()
    t[#t + 1] = r
    while #t > X.ROWS_MAX do table.remove(t, 1) end
end
local function record(s)
    local v = X.Judge(s)
    X.AddRow({ t = stamp(), with = s.with, gm = s.giveMoney, tm = s.getMoney, gv = v.give.value, tv = v.get.value,
        gn = #s.give, tn = #s.get, flags = #v.flags })
end

---------------------------------------------------------------- events
function X.OnEvent(e, a1, a2)
    if e == "TRADE_SHOW" then X.pending = nil; X.Refresh()
    elseif e == "TRADE_PLAYER_ITEM_CHANGED" or e == "TRADE_TARGET_ITEM_CHANGED" or e == "TRADE_MONEY_CHANGED" then X.pending = nil; X.Refresh()
    elseif e == "TRADE_ACCEPT_UPDATE" then
        if num(a1) == 1 and num(a2) == 1 then X.pending = X.Read() else X.pending = nil end
    elseif e == "UI_INFO_MESSAGE" then
        local msg = NS(a2)
        if X.pending and type(msg) == "string" and msg == (_G.ERR_TRADE_COMPLETE or "Trade complete.") then
            local s = X.pending
            X.pending = nil
            record(s)
        end
    elseif e == "TRADE_CLOSED" then X.locked, X.armedAt = false, nil; X.ClearDeal(); if X.UpdateUI then pc(X.UpdateUI) end end
end

---------------------------------------------------------------- the cover and the summary line (hooksecurefunc only; Blizzard frames untouched)
local cover, line
local function build()
    if cover or inCombat() or not (_G.CreateFrame and _G.TradeFrame and _G.TradeFrameTradeButton) then return end
    local btn = _G.TradeFrameTradeButton
    cover = _G.CreateFrame("Button", nil, _G.TradeFrame)
    cover:SetAllPoints(btn)
    cover:SetFrameLevel((btn:GetFrameLevel() or 1) + 5)
    cover:EnableMouse(true)
    local bg = cover:CreateTexture(nil, "OVERLAY"); bg:SetAllPoints(); bg:SetColorTexture(0.55, 0.12, 0.12, 0.95)
    cover.text = cover:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); cover.text:SetPoint("CENTER")
    cover:SetScript("OnClick", function() X.Unlock() end)
    cover:SetScript("OnEnter", function(self)
        if not _G.GameTooltip then return end
        _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        for _, f in ipairs(X.last and X.last.flags or {}) do _G.GameTooltip:AddLine(f.text, 1, 0.8, 0.3, true) end
        _G.GameTooltip:AddLine(L["Click twice within 5 seconds to unlock Accept."], 0.7, 0.7, 0.7, true)
        _G.GameTooltip:Show()
    end)
    cover:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    line = _G.TradeFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    line:SetPoint("TOP", _G.TradeFrame, "BOTTOM", 0, -4)
end
function X.UpdateUI()
    build()
    if not cover then return end
    if X.locked then cover:Show(); cover.text:SetText(X.armedAt and L["Accept anyway"] or L["Check trade"]) else cover:Hide() end
    local v = X.last
    if line and v then
        local th = ns.Theme
        local function c(n) return th and th.CoinShort and th.CoinShort(n) or gold(n) end
        line:SetText(string.format(L["You give %s, you get %s"], c(v.give.value), c(v.get.value)) .. ((v.give.unpriced + v.get.unpriced) > 0 and "+" or ""))
    end
end

if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TRADE_SHOW", "TRADE_PLAYER_ITEM_CHANGED", "TRADE_TARGET_ITEM_CHANGED", "TRADE_MONEY_CHANGED", "TRADE_ACCEPT_UPDATE", "TRADE_CLOSED", "UI_INFO_MESSAGE" }) do pcall(fr.RegisterEvent, fr, e) end
    local G = ns.Guard or function(_, fn) return fn end
    fr:SetScript("OnEvent", G("Trade.OnEvent", function(_, e, a1, a2) X.OnEvent(e, a1, a2) end))
end

---------------------------------------------------------------- John tools (F300). Verb names avoid the protected list; nothing here accepts or trades.
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("trade.value", { kind = "read", desc = "The open trade window: what you give and get in copper, unpriced lines, flags and whether Accept is locked",
        returns = "{ open, give, get, unpriced, flags = {kind}, locked }",
        run = function()
            local v = X.last
            if not v then return { open = false } end
            local k = {}
            for _, f in ipairs(v.flags) do k[#k + 1] = f.kind end
            return { open = true, give = v.give.value, get = v.get.value, unpriced = v.give.unpriced + v.get.unpriced, flags = k, locked = X.locked == true }
        end })
    Tools.Register("trade.recent", { kind = "read", desc = "This character's last finished trades: count, gold given and taken, how many were flagged (no names)",
        args = { n = { type = "number", min = 1, max = 20 } }, returns = "{ n, gave, took, flagged }",
        run = function(a)
            local t, out = rows(), { n = 0, gave = 0, took = 0, flagged = 0 }
            for i = math.max(1, #t - math.floor(a.n or 5) + 1), #t do
                local r = t[i]
                out.n, out.gave, out.took = out.n + 1, out.gave + (r.gm or 0), out.took + (r.tm or 0)
                if (r.flags or 0) > 0 then out.flagged = out.flagged + 1 end
            end
            return out
        end })
    Tools.Register("trade.deal", { kind = "action", desc = "Load the guild deal (loaded orders) for the trade partner, or the named player: what they claimed and the most you pay",
        args = { who = { type = "string", max = 40 } }, returns = "{ items, maxPay } | false",
        run = function(a)
            local who = a.who or (X.snap and X.snap.with)
            local d = X.LoadDeal(who)
            if not d then return false end
            local n = 0
            for _, q in pairs(d.get) do n = n + q end
            return { items = n, maxPay = d.maxPay }
        end })
end

return X
