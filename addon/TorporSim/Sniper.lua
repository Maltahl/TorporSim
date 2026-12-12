-- TorporSim: Market > "Sniper" (F377, clean-room spec tsm-ah-shopping.md S6). While the auction house is open and the player has
-- pressed Start, it runs rounds: one C_AuctionHouse.SearchForItemKeys over the scope (the items of groups with a Snipe operation,
-- F376, plus the watch list, F200; chunks of 20 keys until probe P7 says more fit), then one SendSearchQuery per item whose cheapest
-- is at or under its max. A listing at or under max that was not there last round goes on top of the hit list, with a sound. Rounds
-- wait for the AH throttle and pause between them (30 s, setting 10-120). It stops on AH close, combat or Stop. Buying is
-- Shop.Buyer's flow (ask the price, confirm; one hardware click per protected call, never above the max); nothing buys by itself.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local N = { CHUNK = 20, WAIT = 20, PAUSE = 30, PAUSE_MIN = 10, PAUSE_MAX = 120, HITS_MAX = 100 }
ns.Sniper = N

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, max, min = math.floor, math.max, math.min
local function now() return num(pc(_G.GetTime)) or os.time() end

---------------------------------------------------------------- settings (per account: TorporSimDB.sniper)
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.sniper) ~= "table" then d.sniper = {} end
    return d.sniper
end
local function clampPause(s) return max(N.PAUSE_MIN, min(N.PAUSE_MAX, floor(num(s) or N.PAUSE))) end
function N.Pause() return clampPause(db().pause) end
function N.SetPause(s) local v = clampPause(s); db().pause = v; return v end
function N.SoundOn() return db().sound ~= false end
function N.SetSound(on) db().sound = on and true or false end

---------------------------------------------------------------- scope: { {id, max} } from the snipe groups + the watch list
-- an item in both gets the higher max (the wider net); an item whose max has no data yet (no market value) is left out
function N.Scope(ah)
    local by = {}
    local G, A = ns.Groups, ns.AuctionTools
    if G and G.DB and G.Price then
        for _, e in pairs(G.DB().tree) do
            for id in pairs(type(e.items) == "table" and e.items or {}) do
                local v = num((G.Price(id, "snipe", "max", ah)))
                if v and v > 0 then by[id] = max(by[id] or 0, v) end
            end
        end
    end
    if A and A.Watch then
        for id, w in pairs(A.Watch() or {}) do
            local v = type(w) == "table" and num(w.p)
            if num(id) and v and v > 0 then by[num(id)] = max(by[num(id)] or 0, v) end
        end
    end
    local out = {}
    for id, m in pairs(by) do out[#out + 1] = { id = id, max = m } end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

---------------------------------------------------------------- the round engine (pure; api injected, see N.ClientAPI)
-- api: keys(ids) (SearchForItemKeys), results() -> {{id, min}}, item(id) (SendSearchQuery), listings(id) -> {{auction, unit, qty}},
-- throttleReady() -> bool, after(s, fn), sound(), busy() -> true while a full scan (AH.lua) owns the browse results.
function N.Engine(api)
    local E = { running = false, state = "idle", round = 0, hits = {}, msg = nil, items = 0 }
    local Br = ns.Browse
    local Q = Br and Br.Queue and Br.Queue(api.throttleReady) or { Send = function(fn) fn() end, Ready = function() end }
    local maxOf, ids, prev, seen, dismissed, token = {}, {}, {}, {}, {}, {}
    local chunk, check, ci, newN, step = 0, {}, 0, 0, 0
    local nextItem, sendChunk
    -- an answer that never comes (dropped, throttled) skips that query after N.WAIT s instead of stalling the rounds for good
    local function guard()
        step = step + 1
        local s, t = step, token
        api.after(N.WAIT, function()
            if not (E.running and token == t and step == s) then return end
            if E.state == "keys" then sendChunk() elseif E.state == "item" then nextItem() end
        end)
    end
    local function stop(msg) E.running, E.state, E.msg, E.nextAt = false, "idle", msg, nil; Q.waiting = nil; token = {} end
    local function schedule()
        local t, p = token, N.Pause()
        E.state, E.nextAt = "wait", now() + p
        api.after(p, function() if E.running and token == t then E.Next() end end)
    end
    local function finish()
        for i = #E.hits, 1, -1 do if not seen[E.hits[i].auction] then table.remove(E.hits, i) end end -- sold, expired or priced out
        for a in pairs(dismissed) do if not seen[a] then dismissed[a] = nil end end
        prev = seen
        if newN > 0 and N.SoundOn() then pc(api.sound) end
        schedule()
    end
    function nextItem()
        ci = ci + 1
        local id = check[ci]
        if not id then return finish() end
        E.state, E.cur = "item", id
        Q.Send(function() api.item(id); guard() end)
    end
    function sendChunk()
        chunk = chunk + 1
        local c = {}
        for i = (chunk - 1) * N.CHUNK + 1, min(#ids, chunk * N.CHUNK) do c[#c + 1] = ids[i] end
        if #c == 0 then ci = 0; return nextItem() end
        E.state = "keys"
        Q.Send(function() api.keys(c); guard() end)
    end
    function E.Next()
        if not E.running then return end
        if api.busy and api.busy() then return schedule() end -- a full scan is reading the browse results: next pause
        E.round, chunk, check, seen, newN = E.round + 1, 0, {}, {}, 0
        sendChunk()
    end
    -- scope = N.Scope(); -> true | false (E.msg says why)
    function E.Start(scope, inCombat)
        if inCombat then E.msg = L["Not in combat"]; return false end
        if type(scope) ~= "table" or #scope == 0 then E.msg = L["Add a sniper group or watch items first"]; return false end
        maxOf, ids, prev, dismissed, E.hits = {}, {}, {}, {}, {}
        for _, s in ipairs(scope) do if not maxOf[s.id] then maxOf[s.id] = s.max; ids[#ids + 1] = s.id end end
        E.items, E.round, E.running, E.msg, token = #ids, 0, true, nil, {}
        E.Next()
        return true
    end
    function E.Stop() stop(L["Stopped"]) end
    local function hitAt(a) for i, h in ipairs(E.hits) do if h.auction == a then return i end end end
    function E.Event(e, a1)
        if e == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then return Q.Ready() end
        if e == "AUCTION_HOUSE_CLOSED" then if E.running then stop(L["Stopped: the auction house closed"]) end return end
        if e == "PLAYER_REGEN_DISABLED" then if E.running then stop(L["Stopped: combat"]) end return end
        if not E.running then return end
        if e == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and E.state == "keys" then
            for _, r in ipairs(api.results() or {}) do
                local m, lo = maxOf[r.id], num(r.min)
                if m and lo and lo <= m and not check[r.id] then check[r.id] = true; check[#check + 1] = r.id end
            end
            sendChunk()
        elseif (e == "ITEM_SEARCH_RESULTS_UPDATED" or e == "COMMODITY_SEARCH_RESULTS_UPDATED") and E.state == "item" then
            local id = E.cur
            if e == "COMMODITY_SEARCH_RESULTS_UPDATED" and num(a1) and num(a1) ~= id then return end
            if type(a1) == "table" and num(a1.itemID) and num(a1.itemID) ~= id then return end
            local m = maxOf[id]
            for _, l in ipairs(api.listings(id) or {}) do
                local u, a = num(l.unit), l.auction
                if u and a ~= nil and u <= m then
                    seen[a] = true
                    if not prev[a] and not dismissed[a] and not hitAt(a) and #E.hits < N.HITS_MAX then
                        table.insert(E.hits, 1, { id = id, auction = a, unit = u, qty = num(l.qty) or 1, max = m })
                        newN = newN + 1
                    end
                end
            end
            nextItem()
        end
    end
    function E.Dismiss(i) local h = table.remove(E.hits, i); if h then dismissed[h.auction] = true end return h ~= nil end
    -- one click: Shop.Buyer asks the price (or finds the listing), the next click confirms. Never above the sniper max.
    -- by listing, not row number: new hits go on top between a prepared button and its click
    function E.BuyAuction(auction, inCombat)
        local i = auction ~= nil and hitAt(auction)
        local h = i and E.hits[i]
        if inCombat then E.msg = L["Not in combat"]; return false end
        if not h then return false end
        local S = ns.Shop
        E.buyer = E.buyer or (S and S.Buyer and S.Buyer(S.ClientAPI(), function(id, qty) E.Bought(id, qty) end))
        if not E.buyer then return false end
        if E.buyer.state == "idle" then E.buying = h.auction
        elseif E.buying ~= h.auction then E.msg = L["Finish or wait for the other purchase first"]; return false end -- its Click would confirm that one
        local ok = E.buyer.Click({ line = { id = h.id }, toBuy = h.qty, maxEach = h.max, maxTotal = h.unit * h.qty }, inCombat)
        E.msg = E.buyer.msg
        return ok and true or false
    end
    function E.Buy(i, inCombat) local h = E.hits[i]; return E.BuyAuction(h and h.auction, inCombat) end
    function E.Bought(id, qty)
        local i = E.buying and hitAt(E.buying)
        if not i then for j, h in ipairs(E.hits) do if h.id == id then i = j; break end end end
        if i then table.remove(E.hits, i) end
        E.buying = nil
        local S = ns.Shop
        if S and S.Won then pc(S.Won, id, qty, "snipe") end
    end
    -- "Round 12, 38 items, next in 14 s, 3 hits"
    function E.Status()
        if not E.running then return E.msg or L["Stopped"] end
        local nx = E.state == "wait" and E.nextAt and string.format(L[", next in %.0f s"], max(0, E.nextAt - now())) or L[", searching"]
        return string.format(L["Round %.0f, %.0f items%s, %.0f hits"], E.round, E.items, nx, #E.hits)
    end
    return E
end

---------------------------------------------------------------- the live client API
function N.ClientAPI()
    local C = _G.C_AuctionHouse
    if type(C) ~= "table" then C = {} end
    local api = {}
    local function key(id) return pc(C.MakeItemKey, id) end
    function api.keys(ids)
        local ks = {}
        for _, id in ipairs(ids) do local k = key(id); if k then ks[#ks + 1] = k end end
        pc(C.SearchForItemKeys, ks, {})
    end
    function api.results()
        local out = {}
        for _, r in ipairs(pc(C.GetBrowseResults) or {}) do
            local id = type(r) == "table" and type(r.itemKey) == "table" and num(r.itemKey.itemID)
            if id then out[#out + 1] = { id = id, min = num(r.minPrice) } end
        end
        return out
    end
    function api.item(id)
        local E = _G.Enum and _G.Enum.AuctionHouseSortOrder
        pc(C.SendSearchQuery, key(id), { { sortOrder = E and E.Price or 0, reverseSort = false } }, false)
    end
    -- the player's own listings are never hits
    function api.listings(id)
        local out = {}
        local nc = num(pc(C.GetNumCommoditySearchResults, id)) or 0
        if nc > 0 then
            for i = 1, min(nc, 100) do
                local r = pc(C.GetCommoditySearchResultInfo, id, i)
                if type(r) == "table" and num(r.unitPrice) and (num(r.numOwnerItems) or 0) == 0 then
                    out[#out + 1] = { auction = r.auctionID or ("c" .. r.unitPrice .. "x" .. (num(r.quantity) or 0)), unit = num(r.unitPrice), qty = num(r.quantity) or 1 }
                end
            end
            return out
        end
        -- ponytail: the base item key (item level 0); gear with suffix variants is matched by the game per key
        local k = key(id)
        for i = 1, min(num(pc(C.GetNumItemSearchResults, k)) or 0, 100) do
            local r = pc(C.GetItemSearchResultInfo, k, i)
            local q, bo = type(r) == "table" and (num(r.quantity) or 1), type(r) == "table" and num(r.buyoutAmount)
            if bo and q and q > 0 and not r.containsOwnerItem and r.auctionID then out[#out + 1] = { auction = r.auctionID, unit = floor(bo / q), qty = q } end
        end
        return out
    end
    function api.throttleReady() if not C.IsThrottledMessageSystemReady then return true end return pc(C.IsThrottledMessageSystemReady) and true or false end
    function api.after(s, fn) if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(s, fn) end end
    function api.sound() if type(_G.PlaySound) == "function" then pc(_G.PlaySound, _G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING or 8959) end end
    function api.busy() local A = ns.AH; return A and A.Running and A.Running() or false end
    return api
end

local engine
function N.Get() engine = engine or N.Engine(N.ClientAPI()); return engine end
-- Browse.lua leaves the browse results alone while a round reads its keys
function N.Busy() return engine and engine.running and engine.state == "keys" or false end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function ahOpen() local A = ns.AH; return A and A.open and true or false end
function N.Start()
    local E = N.Get()
    if not ahOpen() then E.msg = L["Open the auction house first"]; return false end
    return E.Start(N.Scope(), inCombat())
end
function N.Stop() N.Get().Stop() end

---------------------------------------------------------------- John's tools (F300): reads and safe actions; buying is a prepared button
local TL = ns.Tools
if TL and TL.Register then
    local function hitOut(h)
        local M = ns.Market
        return { item = h.id, name = M and M.NameOf and M.NameOf(h.id) or nil, unit = h.unit, qty = h.qty, max = h.max }
    end
    TL.Register("sniper.status", { kind = "read", desc = "The sniper: running or not, round, items in scope, hits, pause between rounds (s), sound",
        returns = "{ running, round, items, hits, pause, sound, status }",
        run = function()
            local E = engine
            return { running = E and E.running or false, round = E and E.round or 0, items = E and E.items or #N.Scope(), hits = E and #E.hits or 0,
                pause = N.Pause(), sound = N.SoundOn(), status = E and E.Status() or L["Stopped"] }
        end })
    TL.Register("sniper.hits", { kind = "read", desc = "The sniper's hits, newest first: listings at or under the item's sniper max",
        returns = "{ { item, name, unit, qty, max } }",
        run = function() local out = {}; for i, h in ipairs(engine and engine.hits or {}) do if i > 10 then break end out[#out + 1] = hitOut(h) end return out end })
    TL.Register("sniper.start", { kind = "action", desc = "Start the sniper (the auction house must be open; scope = snipe groups + watch list)",
        returns = "{ ok, msg }", run = function() local ok = N.Start(); return { ok = ok, msg = N.Get().msg } end })
    TL.Register("sniper.stop", { kind = "action", desc = "Stop the sniper", run = function() N.Stop(); return { ok = true } end })
    TL.Register("sniper.set_pause", { kind = "action", desc = "Set the pause between sniper rounds in seconds (10-120)",
        args = { seconds = { type = "number", req = true, min = 10, max = 120 } }, returns = "{ pause }",
        run = function(a) return { pause = N.SetPause(a.seconds) } end })
    TL.Register("sniper.dismiss", { kind = "action", desc = "Dismiss sniper hit n (1 = newest); it stays away while still listed",
        args = { n = { type = "number", req = true, min = 1, max = 100 } }, run = function(a) return { ok = engine and engine.Dismiss(a.n) or false } end })
    TL.Register("sniper.prepare_buy", { kind = "prepare", desc = "A button that buys sniper hit n (1 = newest): first click asks the price, the next confirms",
        args = { n = { type = "number", req = true, min = 1, max = 100 } }, returns = "{ prepared = label }",
        run = function(a)
            local h = engine and engine.hits[a.n]
            if not h then return nil end
            local M = ns.Market
            local auction = h.auction
            return { label = string.format(L["Buy %s"], M and M.NameOf and M.NameOf(h.id) or ("#" .. h.id)), click = function() N.Get().BuyAuction(auction, inCombat()) end }
        end })
end

---------------------------------------------------------------- the Sniper page (Market tab): controls on top, hits below
function N.Build(parent)
    local Th, M = ns.Theme, ns.Market
    if not (_G.CreateFrame and Th) then return nil end
    local CF = _G.CreateFrame
    local f = CF("Frame", nil, parent)
    f:SetAllPoints()
    local startB = Th.Button(f, L["Start"], 90, function() local E = N.Get(); if E.running then E.Stop() else N.Start() end f:Paint() end, true, 22)
    startB:SetPoint("TOPLEFT", 10, -8)
    startB.tip = L["Search the snipe groups' items and your watch list again and again while the auction house is open"]
    local pl = Th.Text(f, L["Pause (s)"], Th.C.muted); pl:SetPoint("LEFT", startB, "RIGHT", 14, 0)
    local ok, eb = pcall(CF, "EditBox", nil, f, "InputBoxTemplate")
    if ok and eb then
        eb:SetSize(36, 20); eb:SetAutoFocus(false); eb:SetNumeric(true); eb:SetPoint("LEFT", pl, "RIGHT", 8, 0)
        local function apply(self) self:SetText(tostring(N.SetPause(self:GetText()))); self:ClearFocus() end
        eb:SetScript("OnEnterPressed", apply); eb:SetScript("OnEditFocusLost", function(self) self:SetText(tostring(N.SetPause(self:GetText()))) end)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    end
    local soundB = Th.Button(f, "", 90, function() N.SetSound(not N.SoundOn()); f:Paint() end, false, 22)
    soundB:SetPoint("LEFT", eb or pl, "RIGHT", 14, 0)
    soundB.tip = L["Play a sound when a round finds new hits"]
    local status = Th.Text(f, "", Th.C.gold); status:SetPoint("TOPLEFT", startB, "BOTTOMLEFT", 0, -8); status:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    local scopeT = Th.Text(f, "", Th.C.muted); scopeT:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -4); scopeT:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    local empty = Th.Text(f, "", Th.C.muted); empty:SetPoint("TOPLEFT", scopeT, "BOTTOMLEFT", 0, -16)
    local rows = {}
    local function row(i)
        if rows[i] then return rows[i] end
        local r = Th.Row(f, 24)
        r:SetPoint("TOPLEFT", 4, -78 - (i - 1) * 26); r:SetPoint("RIGHT", f, "RIGHT", -4, 0)
        r.val:SetWidth(120); r.val:ClearAllPoints(); r.val:SetPoint("RIGHT", -190, 0)
        r.buy = Th.Button(r, L["Buy"], 110, function(self) N.Get().Buy(self.i, inCombat()); f:Paint() end, true, 20)
        r.buy:SetPoint("RIGHT", -70, 0)
        r.x = Th.Button(r, L["Dismiss"], 60, function(self) N.Get().Dismiss(self.i); f:Paint() end, false, 20)
        r.x:SetPoint("RIGHT", -6, 0)
        rows[i] = r
        return r
    end
    function f.Paint()
        local E = N.Get()
        startB:SetText(E.running and L["Stop"] or L["Start"])
        if eb and not eb:HasFocus() then eb:SetText(tostring(N.Pause())) end
        soundB:SetText(N.SoundOn() and L["Sound: on"] or L["Sound: off"])
        status:SetText(E.Status())
        local sc = N.Scope()
        scopeT:SetText(string.format(L["Scope: %.0f items (groups with a Snipe operation + your watch list). Buying: one click asks the price, the next confirms."], #sc))
        empty:SetText(#E.hits == 0 and (#sc == 0 and L["Add a sniper group or watch items first"] or L["No hits yet"]) or "")
        local maxRows = max(0, floor(((num(f:GetHeight()) or 400) - 84) / 26))
        for i = 1, max(#rows, min(#E.hits, maxRows)) do
            local h = i <= maxRows and E.hits[i]
            local r = h and row(i) or rows[i]
            if r then
                if h then
                    local n, ic, q; if M and M.Info then n, ic, q = M.Info(h.id) end
                    r.icon:SetItem(ic or pc(_G.C_Item and _G.C_Item.GetItemIconByID, h.id), q)
                    r.name:SetText(n or (M and M.NameOf and M.NameOf(h.id)) or ("#" .. h.id))
                    r.sub:SetText(string.format(L["x%.0f, max %s"], h.qty, Th.Coin(h.max)))
                    r.val:SetText(Th.Coin(h.unit))
                    r.buy.i, r.x.i = i, i
                    local mine = E.buyer and E.buyer.state ~= "idle" and E.buying == h.auction
                    r.buy:SetText(mine and E.buyer.text or L["Buy"])
                    r.bg:SetShown(i % 2 == 0)
                    r:Show()
                else r:Hide() end
            end
        end
    end
    f:SetScript("OnShow", f.Paint)
    return f
end

---------------------------------------------------------------- wiring
local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end
local page
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED",
        "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
        "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_CLOSED", "PLAYER_REGEN_DISABLED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", GW("Sniper", function(_, e, a1, a2)
        if not engine then return end
        local n = #engine.hits
        engine.Event(e, a1)
        if engine.buyer then pcall(engine.buyer.Event, e, a1, a2); if engine.buyer.msg then engine.msg = engine.buyer.msg end end
        if page and page:IsVisible() then pcall(page.Paint) end
        if #engine.hits ~= n and ns.UI then pc(ns.UI.Refresh) end -- the tab count
    end))
end
local U = ns.UI
if U and U.AddTab then
    U.AddTab("sniper", L["Sniper"], function(pane) page = N.Build(pane); if page then page:Paint() end end, function() if page then page:Paint() end end,
        function() local n = engine and #engine.hits or 0; return n > 0 and tostring(n) or "" end) -- the hit count is the tab's flash
end
