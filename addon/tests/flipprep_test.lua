-- F297 Market > Holidays: the next holidays (the game calendar first, the guild data's yearly day as fallback) and per demand item
-- now / last year's quiet base and peak (PriceHistory, incl. the guild master) / margin after the cut / sold a day / stock to hold.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY = 86400
local NOW = os.time({ year = 2026, month = 12, day = 1, hour = 12 })

local function setup(cal)
    Mock.reset()
    _G.time = function(t) if t then return os.time(t) end return NOW end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.TorporSimDB = { calendar = cal }
    _G.TorporSimGuildData = { meta = { build = "x" }, holidays = {
        { n = "Feast of Winter Veil", lead = 14, h = 432, ym = 12, yd = 15, i = { { 6889, "reagent: Gingerbread Cookie" }, { 2678, "guild pick" } } },
        { n = "Darkmoon Faire", lead = 7, h = 168, i = { { 5134, "quest: Small Furry Paws" } } } } }
    return Mock.load("Json", "AH", "PriceHistory", "Market", "GuildData", "FlipPrep")
end

function T.test_next_holidays_calendar_first_then_yearly()
    local dmf = os.time({ year = 2026, month = 12, day = 8, hour = 4 })
    local ns = setup({ { title = "Darkmoon Faire", kind = "holiday", start = dmf, ["end"] = dmf + 7 * DAY }, { title = "Call to Arms: Warsong Gulch", kind = "pvp", start = NOW, ["end"] = NOW + DAY } })
    local l = ns.FlipPrep.Next(NOW)
    assert(#l == 2, #l)
    assert(l[1].n == "Darkmoon Faire" and l[1].start == dmf and l[1].buyBy == dmf - 7 * DAY, l[1].n)
    local wv = os.time({ year = 2026, month = 12, day = 15, hour = 0 })
    assert(l[2].n == "Feast of Winter Veil" and l[2].start == wv and l[2].stop == wv + 432 * 3600 and not l[2].fromCalendar)
    _G.TorporSimGuildData = nil
    assert(#ns.FlipPrep.Next(NOW) == 0, "no guild data: nothing to show")
end

function T.test_rows_from_last_years_window()
    local ns = setup({})
    local P = ns.PriceHistory
    local wvLast = os.time({ year = 2025, month = 12, day = 15, hour = 0 })
    P.Range = function(id, ah, from)
        if id ~= 6889 then return {} end
        local pts = {}
        for k = -30, -8 do pts[#pts + 1] = { at = wvLast + k * DAY, min = 40, avg = 40, daily = true } end
        for k = 0, 17 do pts[#pts + 1] = { at = wvLast + k * DAY, min = 90, avg = 100, daily = true } end
        for k = 1, 2 do pts[#pts + 1] = { at = NOW - k * DAY, min = 50, mv = 50, qty = 10 } end
        return pts
    end
    P.Demand = function(id) if id == 6889 then return "High", 30 end return nil, 0 end
    local h = ns.FlipPrep.Next(NOW)[1]
    local rows = ns.FlipPrep.Rows(h, "Alliance", NOW)
    local egg = rows[1]
    assert(egg.id == 6889 and egg.why == "reagent: Gingerbread Cookie")
    assert(egg.now == 50 and egg.base == 40 and egg.peak == 100, tostring(egg.now) .. " " .. tostring(egg.base) .. " " .. tostring(egg.peak))
    assert(egg.margin == 45 and egg.perDay == 30 and egg.stock == 540, tostring(egg.margin) .. " " .. tostring(egg.stock))
    local sp = rows[2]
    assert(sp.id == 2678 and sp.now == nil and sp.peak == nil and sp.stock == nil, "no data: nothing guessed")
end

-- last year is thinned: the guild master holds a point per 30 days past 90 days (stamped on its bucket's first day), the own book a point per
-- 30 days past P.THIN_MONTH. Such a point is a month's average, no holiday peak nor quiet base: left out, so the cells say "-", not a wrong number.
function T.test_month_buckets_are_no_peak_or_base()
    local ns = setup({})
    local P = ns.PriceHistory
    local wvLast = os.time({ year = 2025, month = 12, day = 15, hour = 0 })
    P.Range = function(id)
        if id ~= 6889 then return {} end
        local function pt(at, v, src) return { at = at, day = math.floor(at / DAY), avg = v, min = v, daily = true, source = src } end
        return { pt(wvLast - 20 * DAY, 40, "guild"), pt(wvLast + 5 * DAY, 70, "guild"), -- the master's month buckets
            pt(wvLast - 400 * DAY, 10), -- an own month bucket
            { at = NOW - DAY, min = 50, mv = 50, qty = 10 } }
    end
    P.Demand = function() return nil, 0 end
    local egg = ns.FlipPrep.Rows(ns.FlipPrep.Next(NOW)[1], "Alliance", NOW)[1]
    assert(egg.now == 50 and egg.base == nil and egg.peak == nil and egg.margin == nil, tostring(egg.base) .. " " .. tostring(egg.peak))
end

function T.test_head_text()
    local ns = setup({})
    local h = ns.FlipPrep.Next(NOW)[1]
    local s = ns.FlipPrep.HeadText(h, NOW)
    assert(s == "Feast of Winter Veil in 14 days (15 Dec) - buy now", s)
    s = ns.FlipPrep.HeadText(h, h.start - 20 * DAY)
    assert(s == "Feast of Winter Veil in 20 days (15 Dec) - buy from 1 Dec", s)
    s = ns.FlipPrep.HeadText(h, h.start + DAY)
    assert(s == "Feast of Winter Veil is on until 2 Jan - sell now", s)
end

return T
