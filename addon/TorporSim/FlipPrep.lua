-- TorporSim: holiday AH flip prep (F297), shown in the Market tab (the Holidays button, Market.lua): buy a holiday's demand items while
-- they are cheap, sell during the holiday. Holidays + demand items: TorporSim_Guild's Holidays.lua (TorporSimGuildData.holidays, from
-- wago Holidays + QuestieDB holiday quests and the recipes that make their items: tools/build-holiday-pack.mjs). Dates: the game's own
-- calendar (Calendar.lua, TorporSimDB.calendar) first, else the holiday's yearly day. Prices: PriceHistory (own scans + the guild master).
-- Per item: now (the last 3 days), base (last year's window -30..-7 days), peak (the best day of last year's window), margin (peak after
-- the 5% cut - now), a day (PriceHistory.Demand's velocity), stock (a day x the holiday's days). Missing data stays nil (shown "-").
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local FP = {}
ns.FlipPrep = FP

local floor, ceil, max = math.floor, math.ceil, math.max
local DAY, CUT, MAX = 86400, 0.95, 4
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() local ok, t = pcall(_G.time); return num(ok and t) or os.time() end
local function mktime(t) return (_G.time or os.time)(t) end
local function median(a)
    if #a == 0 then return nil end
    table.sort(a)
    local m = floor(#a / 2)
    return #a % 2 == 1 and a[m + 1] or floor((a[m] + a[m + 1]) / 2 + 0.5)
end

local function data()
    local GD = ns.GD
    local d = GD and GD.Data and select(2, pcall(GD.Data))
    return type(d) == "table" and type(d.holidays) == "table" and d.holidays or nil
end
-- the game calendar's next window of a holiday (a title that names it), or nil
local function fromCalendar(name, t)
    local cal = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.calendar
    local n = name:lower()
    for _, e in ipairs(type(cal) == "table" and cal or {}) do
        local ti = type(e.title) == "string" and e.title:lower() or ""
        if e.kind == "holiday" and num(e.start) and num(e["end"]) and e["end"] > t and (ti:find(n, 1, true) or n:find(ti, 1, true)) and ti ~= "" then
            return e.start, e["end"]
        end
    end
end

-- FP.Next(t) -> up to 4 holidays still ahead or running, soonest first: { n, start, stop, lead, buyBy, hours, items = { { id, why } }, fromCalendar }
function FP.Next(t)
    t = t or now()
    local out = {}
    for _, h in ipairs(data() or {}) do
        if type(h.n) == "string" and type(h.i) == "table" then
            local hours = num(h.h) or 24
            local s, e = fromCalendar(h.n, t)
            local cal = s ~= nil
            if not s and num(h.ym) and num(h.yd) then
                local y = tonumber((_G.date or os.date)("%Y", t))
                s = mktime({ year = y, month = h.ym, day = h.yd, hour = 0 })
                if s + hours * 3600 <= t then s = mktime({ year = y + 1, month = h.ym, day = h.yd, hour = 0 }) end
                e = s + hours * 3600
            end
            if s then
                local items = {}
                for _, x in ipairs(h.i) do if num(x[1]) then items[#items + 1] = { id = x[1], why = x[2] } end end
                out[#out + 1] = { n = h.n, start = s, stop = e, lead = num(h.lead) or 14, buyBy = s - (num(h.lead) or 14) * DAY, hours = (e - s) / 3600, items = items, fromCalendar = cal }
            end
        end
    end
    table.sort(out, function(a, b) return a.start < b.start end)
    while #out > MAX do out[#out] = nil end
    return out
end

-- FP.Rows(holiday, ah, t) -> { { id, why, now, base, peak, margin, perDay, stock } } in the holiday's item order
function FP.Rows(h, ah, t)
    t = t or now()
    local P = ns.PriceHistory
    local d = (_G.date or os.date)("*t", h.start)
    d.year = d.year - 1
    local last = mktime(d)
    local out = {}
    for _, it in ipairs(h.items or {}) do
        local nowA, baseA, peak = {}, {}, nil
        for _, p in ipairs(P and P.Range and P.Range(it.id, ah, last - 31 * DAY) or {}) do
            local v, at = num(p.avg or p.mv or p.min), num(p.at)
            if v and at then
                if at >= t - 3 * DAY and at <= t then nowA[#nowA + 1] = v end
                -- a month bucket (the master past 90 days, the own book past THIN_MONTH) is a month's average: no peak, no quiet base
                local month = p.daily and t - at > ((p.source == "guild") and 90 or (P.THIN_MONTH or 365)) * DAY
                if not month and at >= last - 30 * DAY and at < last - 7 * DAY then baseA[#baseA + 1] = v end
                if not month and at >= last and at < last + h.hours * 3600 then peak = max(peak or 0, v) end
            end
        end
        local nowP, base = median(nowA), median(baseA)
        local vel = P and P.Demand and select(3, pcall(P.Demand, it.id, ah, t))
        local perDay = num(vel) and vel > 0 and vel or nil
        local ref = nowP or base
        out[#out + 1] = { id = it.id, why = it.why, now = nowP, base = base, peak = peak, margin = (peak and ref) and floor(peak * CUT - ref + 0.5) or nil,
            perDay = perDay, stock = perDay and ceil(perDay * h.hours / 24) or nil }
    end
    return out
end

-- the Holidays list's header: "<holiday> in N days (15 Dec) - buy now | buy from 1 Dec", "<holiday> is on until 2 Jan - sell now"
local function day(t) return ((_G.date or os.date)("%d %b", t):gsub("^0", "")) end
function FP.HeadText(h, t)
    t = t or now()
    local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
    if t >= h.start then return string.format(L["%s is on until %s - sell now"], h.n, day(h.stop)) end
    local n = ceil((h.start - t) / DAY)
    local when = t >= h.buyBy and L["buy now"] or string.format(L["buy from %s"], day(h.buyBy))
    return string.format(n == 1 and L["%s in %.0f day (%s) - %s"] or L["%s in %.0f days (%s) - %s"], h.n, n, day(h.start), when)
end
