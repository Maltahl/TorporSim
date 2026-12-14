-- P2B.1 (owner wishlist 4.21): the listed quantity gets its own visible place.
-- A LISTED QTY Sub-Chart Strip directly beneath the price plot (cyan/teal bars + 1px bright cap,
-- "Peak"/"0" ticks, a plated "N listed" badge in the right gutter), an always-visible supply summary
-- line ("Listed: now N · avg N · low N · peak N") under the PRICE HISTORY heading, and the volume
-- passed into every chart Set (single panel M.Paint, both detail panels, MarketStats, the site). Red first.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, H = 86400, 3600
local NOW = 1765000000 - 1765000000 % DAY + 10 * H

local function setup(extra)
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = {}
    return Mock.load("Json", "Export", "Import", "AH", "Market", unpack(extra or {}))
end

local function eq(a, b, what) assert(a == b, (what or "value") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a frame that records every call (and the children it creates), so the drawing can be asserted on:
-- colours (SetVertexColor), texts (SetText), and what is handed to the chart (Set args)
local SEQ = 0
local function recFrame()
    local f = { calls = {}, kids = {} }
    return setmetatable(f, { __index = function(_, k)
        return function(self, ...)
            SEQ = SEQ + 1
            local c = { k, ... }
            c.__seq = SEQ
            f.calls[#f.calls + 1] = c
            if k == "CreateTexture" or k == "CreateFontString" or k == "CreateLine" or k == "CreateFont" then
                local kid = recFrame(); f.kids[#f.kids + 1] = kid; return kid
            end
            if k == "SetText" then f.text = tostring((...)) end
            if k == "GetText" then return f.text end
            if k == "GetWidth" or k == "GetHeight" then return 100 end
            if k == "GetStringWidth" then return 10 end
            if k == "GetFrameLevel" then return 1 end
            if k == "IsShown" then return true end
            return nil
        end
    end })
end

local function walk(f, fn) if type(f) ~= "table" then return end; fn(f); for _, k in ipairs(f.kids or {}) do walk(k, fn) end end

-- counts the frames that were coloured (r, g, b, a): one per drawn bar, however many repaints pooled a texture
local function countColor(f, r, g, b, a, since)
    local n = 0
    walk(f, function(x)
        local hit = false
        for _, c in ipairs(x.calls) do
            if c[1] == "SetVertexColor" and c[2] == r and c[3] == g and c[4] == b and (a == nil or c[5] == a)
                and (not since or (c.__seq or 0) > since) then hit = true end
        end
        if hit then n = n + 1 end
    end)
    return n
end

local function hasText(f, s)
    local found = false
    walk(f, function(x) for _, c in ipairs(x.calls) do if c[1] == "SetText" and c[2] == s then found = true end end end)
    return found
end

-- 1. the pure supply stats and the summary line
function T.test_supply_stats_and_line()
    local M = setup().Market
    local now = NOW / DAY
    local vol = { { now - 3, 193 }, { now - 2, 52 }, { now - 1, 8 }, { now, 210 } }
    local q = M.Supply(vol)
    eq(q and q.now, 210, "now is the newest point's quantity")
    eq(q and q.low, 8, "low")
    eq(q and q.peak, 210, "peak")
    eq(q and math.floor(q.avg + 0.5), 116, "avg (193+52+8+210)/4 = 115.75 rounds to 116")
    eq(M.SupplyLine(q), "Listed: now 210 · avg 116 · low 8 · peak 210", "the always-visible supply summary line")
    eq(M.Supply(nil), nil, "no volume: no stats")
    eq(M.Supply({}), nil, "empty volume: no stats")
    eq(M.SupplyLine(nil), nil, "no stats: no line")
    local z = M.Supply({ { now, 0 } })
    eq(z and z.now, 0, "zero listings: now 0")
    eq(M.SupplyLine(z), "Listed: now 0 · avg 0 · low 0 · peak 0", "zero listings line")
end

-- 2. the price chart draws the LISTED QTY strip: cyan bars, bright caps, axis ticks, plated badge; the faint grey bars are gone
function T.test_price_chart_draws_the_listed_qty_strip()
    local M = setup().Market
    local real = _G.CreateFrame
    _G.CreateFrame = recFrame
    local now = NOW / DAY
    local c = M.PriceChart(recFrame(), 300, 200)
    local vol = { { now - 2, 40 }, { now - 1, 90 }, { now, 60 } }
    c:Set({ { now - 2, 500 }, { now - 1, 400 }, { now, 300 } }, { { now - 1, 250 }, { now, 200 } }, nil, nil, nil, nil, vol)
    local q = c.qty
    assert(type(q) == "table", "the chart exposes the listed-qty stats")
    eq(q.now, 60); eq(q.low, 40); eq(q.peak, 90)
    eq(math.floor(q.avg + 0.5), 63, "avg (40+90+60)/3 = 63.33")
    eq(countColor(c, 0.22, 0.74, 0.97, 0.48), 3, "cyan bars, one per listed point")
    eq(countColor(c, 0.55, 0.93, 1, 0.95), 3, "1px bright caps")
    eq(countColor(c, 0.6, 0.63, 0.68, 0.18), 0, "the old faint grey volume ticks are gone")
    assert(hasText(c, "Peak"), "the strip's peak tick on the left axis")
    assert(hasText(c, "0"), "the strip's zero tick on the left axis")
    assert(hasText(c, "60 listed"), "the plated badge shows the current listed count")
    -- without volume: no strip, no badge, no stats
    local since = SEQ
    c:Set({ { now - 2, 500 } }, {}, nil, nil, nil, nil, nil)
    eq(rawget(c, "qty"), nil, "no volume: no supply stats")
    eq(countColor(c, 0.22, 0.74, 0.97, 0.48, since), 0, "no volume: no cyan bars")
    _G.CreateFrame = real
end

-- 3. the strip is drawn even when the item has listings but no priced auctions (the empty-path frame)
function T.test_price_chart_qty_strip_without_price_points()
    local M = setup().Market
    local real = _G.CreateFrame
    _G.CreateFrame = recFrame
    local now = NOW / DAY
    local c = M.PriceChart(recFrame(), 300, 200)
    c:Set({}, {}, nil, nil, nil, nil, { { now - 1, 25 }, { now, 7 } })
    local q = c.qty
    assert(type(q) == "table" and q.now == 7 and q.peak == 25, "qty from a listings-only frame")
    eq(countColor(c, 0.22, 0.74, 0.97, 0.48), 2, "cyan bars without a price line")
    assert(hasText(c, "7 listed"), "the badge on a listings-only frame")
    _G.CreateFrame = real
end

-- 4. the single-panel M.Paint hands the volume (and the range average) to the chart, and fills the supply line
function T.test_paint_passes_vol_and_supply_to_the_single_panel_chart()
    local ns = setup()
    local M, A = ns.Market, ns.AH
    local acc = {}
    A.Add(acc, 7, 5, 175); A.Add(acc, 7, 13, 403); A.Add(acc, 7, 2, 70); A.Add(acc, 7, 3, nil)
    local items = A.Summarize(acc)
    A.Save(items, NOW, nil, nil)
    local function stub() return setmetatable({}, { __index = function() return function() end end }) end
    local chart = { Set = function(self, ...) self.last = { ... } end }
    local supply = { SetText = function(self, s) self.text = s end }
    local v = {
        parts = {}, icon = stub(), name = stub(), age = stub(), empty = stub(), hint = stub(), note = stub(),
        bags = stub(), plan = stub(), search = stub(), post = stub(), cancel = stub(),
        chart = chart, supply = supply, c = { w = 280 }, compact = false,
        grid = { { stub(), stub(), stub(), stub() }, { stub(), stub(), stub(), stub() }, { stub(), stub(), stub(), stub() },
            { stub(), stub(), stub(), stub() }, { stub(), stub(), stub(), stub() } },
    }
    M.Paint(v, 7)
    local vol = chart.last[7]
    assert(type(vol) == "table" and #vol > 0, "the single-panel chart gets the listed quantity")
    local found = false
    for _, p in ipairs(vol) do if p[2] == items[7].qty then found = true end end
    assert(found, "the quantity from the scan is in the series")
    assert(type(supply.text) == "string" and supply.text:find("Listed: now", 1, true), "the supply summary line under the heading: " .. tostring(supply.text))
end

-- 5. the two detail panels: a supply summary line and a "Listed qty" legend swatch, filled on :Set
function T.test_panel_has_supply_line_and_qty_swatch()
    local ns = setup()
    local M, A = ns.Market, ns.AH
    local acc = {}
    A.Add(acc, 7, 5, 175); A.Add(acc, 7, 13, 403); A.Add(acc, 7, 2, 70); A.Add(acc, 7, 3, nil)
    local items = A.Summarize(acc)
    A.Save(items, NOW, nil, nil)
    local real = _G.CreateFrame
    _G.CreateFrame = recFrame
    local v = M.Detail(recFrame())
    assert(v, "the detail constructs on the mock frames")
    local p = v.fac
    assert(p and type(p.supply) == "table", "the panel has a supply summary line")
    assert(type(p.qtySw) == "table", "the legend has a Listed qty swatch")
    local seen
    local realSet = p.chart.Set
    p.chart.Set = function(self, ...) seen = { ... }; return realSet(self, ...) end
    p.Set(M.Model(7, M.Env(7)), "Alliance", nil, NOW) -- p.Set is a plain function (M.PaintDetail calls v.fac.Set(mf, ...)), not a method
    local vol = seen and seen[7]
    assert(type(vol) == "table" and #vol > 0, "the detail panel's chart gets the listed quantity")
    local found = false
    for _, q in ipairs(vol) do if q[2] == items[7].qty then found = true end end
    assert(found, "the quantity from the scan is in the detail panel's series")
    local txt
    walk(p.supply, function(x) for _, c in ipairs(x.calls) do if c[1] == "SetText" and type(c[2]) == "string" then txt = c[2] end end end)
    assert(txt and txt:find("Listed: now", 1, true), "the supply line is painted: " .. tostring(txt))
    _G.CreateFrame = real
end

-- 6. MarketStats' chart: the same cyan qty strip instead of the faint grey bars, with a Peak tick
function T.test_market_stats_chart_has_the_cyan_qty_strip()
    local ns = setup({ "PriceHistory", "Panels", "MarketStats" })
    local S, P = ns.MarketStats, ns.PriceHistory
    local st = ns.AH.Store("Alliance")
    for d = 5, 1, -1 do P.Record(st, { [7] = { min = 100 + d, qty = 50 + d } }, NOW - d * DAY) end
    local real = _G.CreateFrame
    _G.CreateFrame = recFrame
    local f = S.Build(recFrame())
    assert(f, "the stats page constructs on the mock frames")
    f:Show1(7)
    assert(f.chart, "the page exposes its chart for the test")
    local n = 0
    for _, p in ipairs(P.Range(7, "Alliance") or {}) do if p.qty and p.qty > 0 then n = n + 1 end end
    assert(n == 5, "recorded points with quantity: " .. n)
    eq(countColor(f.chart, 0.22, 0.74, 0.97, 0.48), n, "cyan qty bars, one per recorded point")
    assert(hasText(f.chart, "Peak"), "the strip's peak tick")
    eq(countColor(f.chart, 0.6, 0.63, 0.68, 0.18), 0, "the faint grey bars are gone")
    _G.CreateFrame = real
end

return T