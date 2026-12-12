-- TorporSim: John's market tools (F094, via the F300 registry). Read-only answers built from the rules the Market tab already uses:
-- the Blackwater arbitrage feed (Market.Flips over both auction houses of this realm, the 15% Blackwater cut), the undercut / liquidity
-- advice for one item (PriceRule.Suggest + BuyAdvice + PriceHistory.Demand) and the cheapest times of the week (PriceHistory.HourOfWeek).
-- Item prices and scan ages only: never gold, alts or mail. Posting and buying stay clicks in the Market tab (protected).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local MT = {}
ns.MarketTools = MT

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() local f = _G.time; return type(f) == "function" and num(f()) or os.time() end
local floor = math.floor

-- the top n flips between the faction AH and Blackwater. -> { n (all), list = { { i, b, s, e, q, m, w } }, missing = AH without a scan }
-- b / s are one letter (A / H / N) and w is 1 or absent, so two rows (the max) stay under Tools.RESULT_MAX (160) for the John strip.
function MT.Flips(dir, n)
    local A, M = ns.AH, ns.Market
    if not (A and M and M.Flips) then return { n = 0 } end
    local fac, neu = A.Latest(A.Mine()), A.Latest("Neutral")
    if not (fac and neu) then return { n = 0, missing = neu and A.Mine() or "Neutral" } end
    local rows = M.Flips(fac, neu, { dir = dir ~= "both" and dir or nil, t = now() })
    local out = {}
    for i = 1, math.min(n or 2, 2, #rows) do
        local x = rows[i]
        out[i] = { i = x.id, b = tostring(x.buy or "?"):sub(1, 1), s = tostring(x.sell or "?"):sub(1, 1), e = x.each, q = x.qty, m = math.min(floor((x.margin or 0) * 100 + 0.5), 9999), w = x.warn and 1 or nil }
    end
    return { n = #rows, list = out }
end

-- what to post at and whether it sells. -> { item, price, why, lowest, avg, floor, verdict, demand, vel }
function MT.Advice(id, ah)
    local R, H = ns.PriceRule, ns.PriceHistory
    local r = { item = id, verdict = "thin" }
    local key = ah
    if R and R.Suggest then
        local ok, price, s = pcall(R.Suggest, id, ah)
        if ok and type(s) == "table" then
            r.price, r.why, r.lowest, r.avg, r.floor = price, s.why, s.lowest, s.avg, s.floor
            key = key or s.key
        end
    end
    if R and R.BuyAdvice then
        local ok, b = pcall(R.BuyAdvice, id, ah)
        if ok and type(b) == "table" then r.verdict = b.verdict end
    end
    if H and H.Demand then
        local ok, dem, vel = pcall(H.Demand, id, key, now())
        if ok then r.demand, r.vel = dem, vel and floor(vel * 10 + 0.5) / 10 or nil end
    end
    return r
end

-- the cheapest weekday and hour, local time. -> { item, best = { wday (1 = Sunday), hour, pct against that day } | nil, learning }
function MT.Cheapest(id, ah)
    local H = ns.PriceHistory
    local hours, days, best = 0, 0, nil
    if H and H.HourOfWeek then
        local ok, _, nh, nd, b = pcall(H.HourOfWeek, id, ah or (ns.AH and ns.AH.Mine and ns.AH.Mine()) or "Neutral")
        if ok then hours, days, best = nh or 0, nd or 0, b end
    end
    local learning = H and H.Learning and H.Learning(hours, days)
    if learning == nil then learning = hours < 8 or days < 5 end
    return { item = id, best = best and { wday = best.wday, hour = best.hour, pct = floor((best.rel - 1) * 100 + 0.5) } or nil, learning = learning and true or false }
end

function MT.RegisterTools()
    local TL = ns.Tools
    if MT.toolsDone or not (TL and TL.Register) then return end
    MT.toolsDone = true
    TL.Register("market.flips", { kind = "read", desc = "Best flips between this realm's faction AH and Blackwater (last scans, after the 5% / 15% cut): buy on one, sell on the other (the top 2, kept to 2 so the result fits John's strip; b / s = A, H or N)",
        args = { dir = { type = "enum", values = { "both", "toNeu", "toFac" } }, n = { type = "number", min = 1, max = 2 } },
        returns = "{ n, list = { { i = item, b = buy AH, s = sell AH (A / H / N), e = profit each (copper), q = qty at that price, m = margin %, w = 1 if stale or thin } }, missing = AH with no scan }",
        run = function(a) return MT.Flips(a.dir or "both", a.n or 2) end })
    TL.Register("market.advice", { kind = "read", desc = "What to post an item at (one copper under the lowest, never under the vendor floor), buy/wait verdict and demand (ah defaults to your faction AH, like market.cheapest)",
        args = { item = { type = "id", req = true }, ah = { type = "enum", values = { "Alliance", "Horde", "Neutral" } } },
        returns = "{ item, price, why, lowest, avg, floor, verdict = buy | wait | split | thin, demand = High | Some | Low | nil, vel = per day }",
        run = function(a) return MT.Advice(a.item, a.ah) end })
    TL.Register("market.cheapest", { kind = "read", desc = "The cheapest weekday and hour for an item on an AH from its hourly scans (local time; ah defaults to your faction AH, like market.advice)",
        args = { item = { type = "id", req = true }, ah = { type = "enum", values = { "Alliance", "Horde", "Neutral" } } },
        returns = "{ item, best = { wday 1 = Sunday, hour, pct against that day } | nil, learning }",
        run = function(a) return MT.Cheapest(a.item, a.ah) end })
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
    f:SetScript("OnEvent", function() pcall(MT.RegisterTools) end)
end
