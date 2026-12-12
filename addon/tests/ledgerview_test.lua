-- Ledger page and the Mail Collected popup: every tab paints with a fake client; the popup waits in combat, shows after it,
-- counts up to the exact total and dings once.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = os.time({ year = 2026, month = 12, day = 9, hour = 15 })
local function newFrame()
    local f = { text = "", shown = true, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "GetScript" then return function(s, n) return s.scripts[n] end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsVisible" or k == "IsShown" then return function(s) return s.shown end end
        if k == "GetHeight" or k == "GetWidth" or k == "GetStringHeight" or k == "GetStringWidth" then return function() return 600 end end
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateLine" or k == "GetFontString" then return function() return newFrame() end end
        return function(s) return s end
    end })
end

function T.test_tabs_paint_and_popup_waits_for_combat_then_counts_and_dings()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    local ok, err = pcall(function()
        local ns = Mock.load("Json", "UI", "Panels", "AH", "PriceHistory", "Market", "Ledger", "LedgerView")
        local G, V = ns.Ledger, ns.LedgerView
        G.Record("vendor", 500, NOW - 3600, "Me-Realm"); G.Record("repair", 90, NOW - 1800, "Me-Realm"); G.Balance(10000, NOW, "Me-Realm")
        G.Bought({ id = 5, name = "Ore", q = 3, paid = 300, at = NOW - 60 })
        ns.PriceHistory.Outcome({ k = "sold", id = 5, q = 2, u = 200, at = NOW - 30, money = 380 })
        G.VisitStart(NOW - 10, "Me-Realm"); G.VisitMoney("auction", 380, { id = 5, name = "Ore", q = 2 }); local v = G.VisitEnd()
        local pg = assert(V.Build(newFrame()))
        for _, t in ipairs(V.TABS) do
            for _, r in ipairs(G.RANGES) do pg.S.range = r[1]; pg:Tab(t[1]) end
        end
        pg.S.char = "Me-Realm"; pg:Tab("gold")
        local rows, panel, foot = V.Model("visits", 0, NOW, nil, { now = NOW })
        assert(#rows == 1 and rows[1].cells.tag:find("best haul") and foot:find("1 visits", 1, true), foot)
        -- the popup: in combat it waits
        _G.InCombatLockdown = function() return true end
        assert(V.Popup(v) == "waiting")
        _G.InCombatLockdown = function() return false end
        local dings = 0
        _G.PlaySound = function() dings = dings + 1 end
        local f = assert(V.Popup(v))
        local tick = f.scripts.OnUpdate
        for _ = 1, 40 do if f.scripts.OnUpdate then tick(f, 0.05) end end
        local plain = f.total.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        assert(plain == "3s 80c" and dings == 1, plain)
    end)
    _G.CreateFrame = cf
    assert(ok, err)
end

-- review 4.20 overlaps: a table not laid out yet (width 0) keeps every column, like Theme.FitCols; only a real width drops them
function T.test_fit_keeps_every_column_before_layout()
    Mock.reset()
    local V = Mock.load("Json", "UI", "Panels", "AH", "PriceHistory", "Market", "Ledger", "LedgerView").LedgerView
    local cols = V.COLS.recent
    assert(#V.Fit(cols, 0) == #cols, "width 0 dropped columns: " .. #V.Fit(cols, 0) .. " of " .. #cols)
    assert(#V.Fit(cols, 200) < #cols, "a narrow table drops some")
end

-- F364: the popup and the visits tab list items received (icon, name, AH value), gold by kind, letters sent, returned and left;
-- a visit with only items still gets its popup when the mailbox closes
function T.test_mail_summary_items_kinds_and_letters()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    local ok, err = pcall(function()
        local ns = Mock.load("Json", "UI", "Panels", "AH", "PriceHistory", "Market", "Ledger", "LedgerView")
        local G, V = ns.Ledger, ns.LedgerView
        ns.Market.Price = function(id) return ({ [2589] = 30, [2770] = 100 })[id] end
        ns.Market.RawName = function(id) return ({ [2589] = "Linen Cloth", [2770] = "Copper Ore", [4306] = "Silk Cloth" })[id] end
        _G.C_Item = { GetItemIconByID = function(id) return "icon" .. id end }
        local v = G.VisitStart(NOW - 10, "Me-Realm")
        G.VisitMoney("auction", 900, { id = 2770, name = "Copper Ore", q = 9 }, "ah_sold"); G.VisitMoney("own", 5000, nil, "own")
        v.items = { [2589] = 20, [2770] = 5, [4306] = 1 }
        v.sent = { n = 2, postage = 60, money = 200, alts = 0, items = 3 }
        v.returned, v.left, v.capLeft = 1, 16, 15
        assert(G.VisitEnd() == v)
        local rows, value = V.ItemRows(v)
        assert(#rows == 3 and rows[1].id == 2589 and rows[1].value == 600 and rows[1].icon == "icon2589" and rows[3].value == nil and value == 1100, value)
        local f = assert(V.Popup(v))
        assert(f.items[1].name.text:find("Linen Cloth x20", 1, true) and f.items[1].v.text:find("6s", 1, true), f.items[1].name.text)
        assert(f.bars[1].l.text == "From your characters" and f.bars[2].l.text == "Auction sales", f.bars[1].l.text)
        local letters = f.letters.text
        assert(letters:find("Sent 2", 1, true) and letters:find("1 returned", 1, true) and letters:find("15 more on the server", 1, true), letters)
        local mrows, panel = V.Model("visits", 0, NOW, nil, { now = NOW })
        assert(mrows[1].cells.item:find("26 items", 1, true), mrows[1].cells.item)
        local seen = {}
        for _, p in ipairs(panel) do seen[p[1]] = p[2] end
        assert(seen["Items received"] == "26" and seen["Letters sent"] == "2" and seen["Letters left"] == "16", tostring(seen["Items received"]))
        -- only items, no auction gold: the popup still comes when the mailbox closes
        G.DB().visits = {}
        local w = G.VisitStart(NOW, "Me-Realm"); w.items[2589] = 3
        local kept = G.VisitEnd()
        assert(G.MaybePopup(kept, false) == false and G.MaybePopup(kept, true) == true)
    end)
    _G.CreateFrame = cf
    assert(ok, err)
end

-- F057: the gold tab's pace strip: gold/hour (session) or per day, burn, the next goal's countdown, AH fees
function T.test_pace_strip_lines()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "AH", "PriceHistory", "Market", "Ledger", "LedgerView")
    local V = ns.LedgerView
    local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    local a, b = V.PaceLines({ perHour = 6760, burnHour = 1240, perDay = 1, burnDay = 1, fees = 220, feePct = 0.11, cut = 100, deposits = 120, lost = 2, gross = 2000 },
        { label = "Riding", eta = 2 * 3600 + 600 })
    a, b = plain(a), plain(b)
    assert(a == "Gold/h +67s (no mail) · burn 12s 40c/h · Riding in ~2h 10m", a)
    assert(b == "AH fees 11% of sales: cut 1s, deposits 1s 20c · 2 expired or cancelled", b)
    a, b = V.PaceLines({ perDay = -500, burnDay = 500, fees = 0, cut = 0, deposits = 0, lost = 0, gross = 0 }, { label = "Riding" })
    a, b = plain(a), plain(b)
    assert(a == "Net per day -5s · burn 5s/day · Riding: not at this pace", a)
    assert(b == "AH fees: none in this range", b)
    a = plain((V.PaceLines({ perDay = 10, burnDay = 0, fees = 0, cut = 0, deposits = 0, lost = 0, gross = 0 }, { label = "Riding", eta = 0 })))
    assert(a == "Net per day +10c · burn 0c/day · Riding: ready", a)
    a = plain((V.PaceLines({ net = 250, fees = 0, cut = 0, deposits = 0, lost = 0, gross = 0 }, { label = "Riding" })))
    assert(a == "Net +2.5s · gold/h after 5 min · Riding: not at this pace", a) -- a session under 5 min: no per-day pace
    local rows = V.Model("gold", NOW - 3600, NOW, nil, { now = NOW, exact = true })
    assert(type(rows.pace) == "table" and #rows.pace == 2, "the gold tab carries the strip")
end


-- F374: the Auctions tab (posted / sold / expired / cancelled, sell-through, fees per item), cancel fees in the strip, the CSV copy box
function T.test_auctions_tab_and_csv_copy_box()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.time = function() return NOW end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    local ok, err = pcall(function()
        local ns = Mock.load("Json", "UI", "Panels", "AH", "PriceHistory", "Market", "Ledger", "LedgerView")
        local G, V = ns.Ledger, ns.LedgerView
        local function plain(x) return (tostring(x):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
        local l = G.DB()
        for i = 1, 3 do l.posts[i] = { t = NOW - 100 + i, c = "Me-Realm", id = 5, q = 1, dep = 60 } end
        l.cancels[1] = { t = NOW - 20, c = "Me-Realm", id = 5, fee = 300 }
        ns.PriceHistory.Outcome({ k = "sold", id = 5, q = 1, u = 200, at = NOW - 30, money = 190, c = "Me-Realm" })
        ns.PriceHistory.Outcome({ k = "expired", id = 5, q = 1, at = NOW - 25, c = "Me-Realm" })
        ns.PriceHistory.Outcome({ k = "cancelled", id = 5, q = 1, at = NOW - 10, c = "Me-Realm" })
        local found
        for _, t in ipairs(V.TABS) do if t[1] == "auctions" then found = true end end
        assert(found and V.COLS.auctions, "an Auctions tab")
        local rows, panel, foot = V.Model("auctions", 0, NOW, nil, { now = NOW })
        local c = rows[1].cells
        assert(#rows == 1 and c.posted == "3" and c.sold == "1" and c.expired == "1" and c.cancelled == "1" and c.through == "33%", c.through)
        assert(plain(c.fees) == "4s 80c", plain(c.fees)) -- 3 deposits of 60c + a 3s cancel fee
        local seen = {}
        for _, p in ipairs(panel) do seen[p[1]] = plain(p[2]) end
        assert(seen["Posted"] == "3" and seen["Sell-through"] == "33%" and seen["Deposits"] == "1s 80c" and seen["Cancel fees"] == "3s", seen["Deposits"])
        assert(foot:find("1 items", 1, true), foot)
        local _, b = V.PaceLines({ fees = 300, cut = 0, deposits = 0, cancelFees = 300, lost = 1, gross = 0 })
        assert(plain(b) == "AH fees: cut 0c, deposits 0c, cancel fees 3s · 1 expired or cancelled", plain(b))
        -- the copy box: this range's sales and buys as CSV, selected for Ctrl+C
        local pg = assert(V.Build(newFrame()))
        pg.S.range = "all"; pg:Tab("auctions")
        local box = assert(pg:ShowCSV())
        assert(box.edit.text:find("^type,date,character,itemID,item,quantity,each,total\n") and box.edit.text:find("sold,", 1, true), box.edit.text)
        assert(box.shown)
    end)
    _G.CreateFrame = cf
    assert(ok, err)
end

return T
