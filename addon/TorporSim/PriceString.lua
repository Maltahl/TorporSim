-- TorporSim: price strings (F373, clean-room spec tsm-ah-money.md M3/M4; grammar and names are ours). A price string is a small
-- expression that gives a copper value per unit, used by operation fields, the search box's max part, watch targets and tooltips:
--   money 5g20s / 75s / 30c / 1234 (copper) · a source name (PS.SOURCES) or source(itemID) · percent 90% mv · + - * / and brackets
--   min max avg first (skip no value) · round(x[, step]) · ifgt(a, b, then[, else]) · iflt(...) · check(x, then[, else]) (x > 0)
-- "No value" is nil, never 0, and poisons arithmetic. Compile once to a small tree (no loadstring); errors carry the 1-based
-- position ("unknown source 'mvv' at 5") so a save can refuse them. Eval is pure over a getter; PS.Value reads our own data and
-- caches per item per scan. No TradeSkillMaster source of any kind (clean-room rule).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local PS = { MAX_DEPTH = 5 }
ns.PriceString = PS

local floor = math.floor
local DAY = 86400
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function pos(v) v = num(v); return v and v > 0 and v or nil end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function now() return num(pc(_G.time)) or os.time() end

---------------------------------------------------------------- sources (M3): (id, ah) -> copper | nil
-- the scan row through Market's RMT guard (Market.Guarded, 4.20.1): a gold seller's 90g listing is no lowest or market value
local function scanItem(id, ah)
    local A, M = ns.AH, ns.Market
    local st = A and A.Latest and pc(A.Latest, ah)
    local e = type(st) == "table" and type(st.items) == "table" and st.items[id]
    if type(e) ~= "table" then return nil end
    local g = M and M.GuardedAt and pc(M.GuardedAt, st, id)
    return type(g) == "table" and g or e
end
-- history points of the last `days`, without those over the item's RMT cap
local function points(id, ah, days)
    local P, A, M = ns.PriceHistory, ns.AH, ns.Market
    local pts = P and P.Range and pc(P.Range, id, ah, now() - days * DAY) or {}
    local cap = M and M.CapOf and A and A.Latest and pc(M.CapOf, pc(A.Latest, ah), id)
    if not cap then return pts end
    -- Market.SaneSeries' rule: a point whose lowest is over the cap goes; else its averages over the cap are cut to its lowest
    local out = {}
    for _, p in ipairs(pts) do
        local lo = pos(p.min) or pos(p.median) or pos(p.mv) or pos(p.avg)
        if lo and lo <= cap then
            local c = p
            for _, k in ipairs({ "mv", "median", "avg", "max", "close" }) do
                if (pos(p[k]) or 0) > cap then
                    if c == p then c = {}; for k2, x in pairs(p) do c[k2] = x end end
                    c[k] = lo
                end
            end
            out[#out + 1] = c
        end
    end
    return out
end
-- average of daily market values over the last `days` (a day = the mean of its points)
local function avgDays(days)
    return function(id, ah)
        local by, order = {}, {}
        for _, p in ipairs(points(id, ah, days)) do
            local v, d = pos(p.mv) or pos(p.avg) or pos(p.median) or pos(p.min), floor((num(p.at) or 0) / DAY)
            if v then
                if not by[d] then by[d] = { 0, 0 }; order[#order + 1] = d end
                by[d][1], by[d][2] = by[d][1] + v, by[d][2] + 1
            end
        end
        if #order == 0 then return nil end
        local s = 0
        for _, d in ipairs(order) do s = s + by[d][1] / by[d][2] end
        return floor(s / #order + 0.5)
    end
end
local LEDGER_DAYS = 30 -- spec M2/M3: our own ledger averages over the last 30 days (records carry no AH key: all AHs)
local function ledgerSales(id)
    local G = ns.Ledger
    local out, t = {}, now()
    for _, x in ipairs(G and G.Sales and pc(G.Sales, t - LEDGER_DAYS * DAY, t) or {}) do
        if x.kind == "ah" and x.id == id and pos(x.q) and pos(x.gross) then out[#out + 1] = x end
    end
    return out
end

local S = {}
PS.SOURCES = S
function S.lowest(id, ah) local e = scanItem(id, ah); return e and pos(e.min) end
function S.mv(id, ah) local e = scanItem(id, ah); return e and (pos(e.mv) or pos(e.median)) end
S.avg1, S.avg7, S.avg14, S.avg30 = avgDays(1), avgDays(7), avgDays(14), avgDays(30)
function S.median7(id, ah) -- median of the daily lowest
    local low, days = {}, {}
    for _, p in ipairs(points(id, ah, 7)) do
        local v, d = pos(p.min), floor((num(p.at) or 0) / DAY)
        if v and (not low[d] or v < low[d]) then if not low[d] then days[#days + 1] = d end; low[d] = v end
    end
    if #days == 0 then return nil end
    local l = {}
    for i, d in ipairs(days) do l[i] = low[d] end
    table.sort(l)
    local n = #l
    return n % 2 == 1 and l[(n + 1) / 2] or floor((l[n / 2] + l[n / 2 + 1]) / 2 + 0.5)
end
function S.guild(id, ah) local G = ns.GuildPrices; return G and G.Source and pos(select(2, pc(G.Source, id, ah))) end
-- blizz: the Blizzard AH feed's current median (F296, PriceHistory.Blizzard; Alliance and Blackwater only)
function S.blizz(id, ah) local P = ns.PriceHistory; local b = P and P.Blizzard and pc(P.Blizzard, id, ah); return b and pos(b.median) end
-- ponytail: no addon-side feed for these yet (server via TorporSync: Umbral, F192 imported); names reserved, no value
function S.umbral() return nil end
function S.imported() return nil end
function S.vendorsell(id) local R = ns.PriceRule; return R and R.VendorPrice and pos(pc(R.VendorPrice, id)) end
function S.vendorbuy(id) local d = _G.TorporSimDB; return type(d) == "table" and type(d.vendorSeen) == "table" and pos(d.vendorSeen[id]) or nil end
function S.craftcost(id) local G = ns.Ledger; return G and G.CraftCost and pos((pc(G.CraftCost, id))) end
function S.avgbuy(id)
    local G = ns.Ledger
    local l = G and G.DB and pc(G.DB)
    local paid, q, from = 0, 0, now() - LEDGER_DAYS * DAY
    for _, b in ipairs(type(l) == "table" and l.bought or {}) do
        if b.id == id and pos(b.q) and num(b.paid) and (num(b.t) or 0) >= from then paid, q = paid + b.paid, q + b.q end
    end
    return q > 0 and floor(paid / q + 0.5) or nil
end
function S.avgsell(id)
    local g, q = 0, 0
    for _, x in ipairs(ledgerSales(id)) do g, q = g + x.gross, q + x.q end
    return q > 0 and floor(g / q + 0.5) or nil
end
function S.lastsell(id)
    local best
    for _, x in ipairs(ledgerSales(id)) do if not best or (num(x.t) or 0) >= (num(best.t) or 0) then best = x end end
    return best and floor(best.gross / best.q + 0.5) or nil
end
function S.disenchant(id, ah)
    local D = ns.Disenchant
    return D and D.ItemValue and pos((pc(D.ItemValue, id, function(m) return S.mv(m, ah) end))) or nil
end
function S.my(id) local R = ns.PriceRule; return R and R.My and pos(pc(R.My, id)) end

---------------------------------------------------------------- compile: text -> tree | nil, "why at N"
-- functions: name -> min args, max args (nil = any)
local FUNCS = { min = { 1 }, max = { 1 }, avg = { 1 }, first = { 1 }, round = { 1, 2 }, ifgt = { 3, 4 }, iflt = { 3, 4 }, check = { 2, 3 } }
local UNIT = { g = 10000, s = 100, c = 1 }

local function lex(s)
    local toks, i, n = {}, 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if c:match("%s") then i = i + 1
        elseif c:match("[%d%.]") then
            local v, j, money = 0, i, false
            while true do -- 5g20s3c: one token
                local a, b, d, u = s:find("^(%d*%.?%d+)([gsc])", j)
                if not a then break end
                v, j, money = v + tonumber(d) * UNIT[u], b + 1, true
            end
            if not money then
                local a, b = s:find("^%d*%.?%d+", i)
                if not a then return nil, "unexpected '" .. c .. "' at " .. i end
                v, j = tonumber(s:sub(a, b)), b + 1
            end
            toks[#toks + 1] = { t = "num", v = v, p = i, money = money, raw = s:sub(i, j - 1) }
            i = j
        elseif c:match("[%a_]") then
            local a, b = s:find("^[%a_][%w_]*", i)
            toks[#toks + 1] = { t = "name", v = s:sub(a, b), p = i }
            i = b + 1
        elseif c:match("[%+%-%*/%%%(%),]") then toks[#toks + 1] = { t = c, p = i }; i = i + 1
        else return nil, "unexpected '" .. c .. "' at " .. i end
    end
    toks[#toks + 1] = { t = "end", p = n + 1 }
    return toks
end

function PS.Compile(text)
    if type(text) ~= "string" then return nil, "empty price string" end
    local s = text:lower()
    local toks, lerr = lex(s)
    if not toks then return nil, lerr end
    if toks[1].t == "end" then return nil, "empty price string" end
    local k = 1
    local function peek() return toks[k] end
    local function take() k = k + 1; return toks[k - 1] end
    local function fail(tok, why)
        if why then error({ why .. " at " .. tok.p }, 0) end
        if tok.t == "end" then error({ "missing a value at " .. tok.p }, 0) end
        error({ "unexpected '" .. (tok.raw or tok.v or tok.t) .. "' at " .. tok.p }, 0)
    end
    local expr
    local function close()
        local t = peek()
        if t.t ~= ")" then if t.t == "end" then fail(t, "missing ')'") end fail(t) end
        take()
    end
    local function primary()
        local t = take()
        if t.t == "num" then
            if not t.money and peek().t == "%" then
                take()
                local unary = expr("unary")
                return { "%", t.v, unary }
            end
            return { "n", t.v }
        elseif t.t == "(" then
            local e = expr()
            close()
            return e
        elseif t.t == "name" then
            local f = FUNCS[t.v]
            if f then
                if peek().t ~= "(" then fail(peek(), t.v .. " needs '('") end
                take()
                local args = {}
                if peek().t ~= ")" then
                    args[1] = expr()
                    while peek().t == "," do take(); args[#args + 1] = expr() end
                end
                close()
                if #args < f[1] or (f[2] and #args > f[2]) then
                    error({ t.v .. " needs " .. (f[2] and (f[1] .. " or " .. f[2]) or ("at least " .. f[1])) .. " values at " .. t.p }, 0)
                end
                return { "f", t.v, args }
            end
            if not S[t.v] then error({ "unknown source '" .. t.v .. "' at " .. t.p }, 0) end
            if peek().t == "(" then -- source(itemID)
                take()
                local a = peek()
                if a.t ~= "num" or a.money or a.v < 1 or a.v ~= floor(a.v) then fail(a, t.v .. " needs an item id") end
                take()
                close()
                return { "s", t.v, a.v }
            end
            return { "s", t.v }
        end
        k = k - 1
        fail(t)
    end
    local function unary()
        if peek().t == "-" then take(); return { "neg", unary() } end
        return primary()
    end
    local function term()
        local a = unary()
        while peek().t == "*" or peek().t == "/" do local op = take().t; a = { op, a, unary() } end
        return a
    end
    function expr(level)
        if level == "unary" then return unary() end
        local a = term()
        while peek().t == "+" or peek().t == "-" do local op = take().t; a = { op, a, term() } end
        return a
    end
    local ok, tree = pcall(function()
        local e = expr()
        if peek().t ~= "end" then fail(peek()) end
        return e
    end)
    if ok then return tree end
    if type(tree) == "table" then return nil, tree[1] end
    error(tree, 0)
end

-- -> true | false, "why at N" (the save check of every price-string field)
function PS.Check(text) local t, e = PS.Compile(text); if t then return true end return false, e end

---------------------------------------------------------------- evaluate: tree, item id, get(name, id, depth) -> copper | nil
function PS.Eval(tree, id, get, depth)
    depth = depth or 1
    if type(tree) ~= "table" or depth > PS.MAX_DEPTH then return nil end -- a string that reaches itself stops here
    local ev
    function ev(n)
        local op = n[1]
        if op == "n" then return n[2] end
        if op == "s" then return num(get(n[2], n[3] or id, depth)) end
        if op == "%" then local v = ev(n[3]); return v and v * n[2] / 100 end
        if op == "neg" then local v = ev(n[2]); return v and -v end
        if op == "f" then
            local f, a = n[2], n[3]
            if f == "first" then for _, x in ipairs(a) do local v = ev(x); if v then return v end end return nil end
            if f == "min" or f == "max" or f == "avg" then
                local r, sum, c
                for _, x in ipairs(a) do
                    local v = ev(x)
                    if v then
                        c, sum = (c or 0) + 1, (sum or 0) + v
                        if not r or (f == "min" and v < r) or (f == "max" and v > r) then r = v end
                    end
                end
                if f == "avg" then return c and sum / c end
                return r
            end
            if f == "round" then
                local v, step = ev(a[1]), 1
                if a[2] then step = ev(a[2]) end
                if not v or not step or step <= 0 then return nil end
                return floor(v / step + 0.5) * step
            end
            if f == "ifgt" or f == "iflt" then
                local x, y = ev(a[1]), ev(a[2])
                if not (x and y) then return nil end
                local yes = (f == "ifgt" and x > y) or (f == "iflt" and x < y)
                if yes then return ev(a[3]) end
                return a[4] and ev(a[4]) or nil
            end
            if f == "check" then
                local x = ev(a[1])
                if not x then return nil end
                if x > 0 then return ev(a[2]) end
                return a[3] and ev(a[3]) or nil
            end
            return nil
        end
        local x, y = ev(n[2]), ev(n[3])
        if not (x and y) then return nil end
        if op == "+" then return x + y elseif op == "-" then return x - y elseif op == "*" then return x * y end
        return y ~= 0 and x / y or nil
    end
    return ev(tree)
end

---------------------------------------------------------------- our data: compiled once, cached per item per scan
PS.trees, PS.cache, PS.cacheKey = {}, {}, nil
-- forget cached values (a My price changed, ...); the next scan does it by itself
function PS.Flush() PS.cache = {} end
-- copper (whole) | nil, err. ah = "Alliance" | "Horde" | "Neutral" | nil (the open AH, else the player's)
function PS.Value(text, id, ah)
    id = num(id)
    if type(text) ~= "string" then return nil, "empty price string" end
    local c = PS.trees[text]
    if not c then
        local t, e = PS.Compile(text)
        c = { t = t, e = e }
        PS.trees[text] = c
    end
    if not c.t then return nil, c.e end
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest, ah)
    -- per scan, and at most a minute old: ledger, guild and vendor sources change between scans (or with no scan at all)
    local key = tostring(ah) .. "@" .. tostring(type(st) == "table" and st.at or "") .. "@" .. floor(now() / 60)
    if key ~= PS.cacheKey then PS.cache, PS.cacheKey = {}, key end
    local ck = text .. "\0" .. tostring(id)
    local v = PS.cache[ck]
    if v == nil then
        v = PS.Eval(c.t, id, function(name, i) local f = S[name]; return f and pc(f, i, ah) end) or false
        PS.cache[ck] = v
    end
    if not v then return nil end
    return floor(v + 0.5)
end
-- source names, sorted (John, help text)
function PS.Names() local t = {}; for k in pairs(S) do t[#t + 1] = k end; table.sort(t); return t end

---------------------------------------------------------------- John's tools (F300): reads only
local TL = ns.Tools
if TL and TL.Register then
    local AH = { type = "enum", values = { "Alliance", "Horde", "Neutral" } }
    TL.Register("price.check", { kind = "read", desc = "Check a price string (e.g. '90% mv', 'first(avg7, mv)'); the error says where",
        args = { text = { type = "string", req = true, max = 200 } }, returns = "{ ok, err }",
        run = function(a) local ok, e = PS.Check(a.text); return { ok = ok, err = e } end })
    TL.Register("price.value", { kind = "read", desc = "A price string's value for an item (copper per unit; none = no data)",
        args = { text = { type = "string", req = true, max = 200 }, item = { type = "id", req = true }, ah = AH }, returns = "{ value | nil, err }",
        run = function(a) local v, e = PS.Value(a.text, a.item, a.ah); return { value = v, err = e } end })
    TL.Register("price.sources", { kind = "read", desc = "The source names a price string can use", returns = "{ name }",
        run = function() return PS.Names() end })
end
