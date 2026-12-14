-- TorporSim: decode a plan string "TSIM-PLAN1:" (or old "TSIM1:") .. base64(JSON) .. "." .. crc32hex (made by the site, plan-export.js),
-- and pack/unpack the TSIM-CHAR1 / TSIM-RAID1 export strings (docs/addon-strings.md).
-- Pure Lua 5.1. Never raises: ImportPlan returns false + an error message on any bad input.
local _, ns = ...
ns = ns or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L

local MAX_STRING = 32768
local CAPS = { slots = 30, top = 15, drops = 400, runs = 50, pawn = 2000, names = 200, bis = 8, plans = 12, up = 400, upWorn = 20 }

local bit = _G.bit
if not bit then local ok, b = pcall(require, "bit"); if ok then bit = b end end
if not bit then
    -- pure-Lua fallback (4.22.1 audit): only the three ops CRC32 needs, 32 rounds of doubles each,
    -- exact below 2^32. Slow but correct, so plans still decode on clients without a bit library.
    local function bxor(a, b)
        local r, m = 0, 1
        for _ = 1, 32 do
            local x, y = a % 2, b % 2
            if x ~= y then r = r + m end
            a, b, m = (a - x) * 0.5, (b - y) * 0.5, m * 2
        end
        return r
    end
    local function band(a, b)
        local r, m = 0, 1
        for _ = 1, 32 do
            local x, y = a % 2, b % 2
            if x == 1 and y == 1 then r = r + m end
            a, b, m = (a - x) * 0.5, (b - y) * 0.5, m * 2
        end
        return r
    end
    local function rshift(a, n)
        for _ = 1, n do a = (a - a % 2) * 0.5 end
        return a
    end
    bit = { bxor = bxor, band = band, rshift = rshift }
end

-- CRC32 (poly 0xEDB88320), bitwise, no table.
local function crc32(s)
    local c = 0xFFFFFFFF
    for i = 1, #s do
        c = bit.bxor(c, s:byte(i)) % 4294967296
        for _ = 1, 8 do
            local low = bit.band(c, 1)
            c = bit.rshift(c, 1) % 4294967296
            if low == 1 then c = bit.bxor(c, 0xEDB88320) % 4294967296 end
        end
    end
    return bit.bxor(c, 0xFFFFFFFF) % 4294967296
end
ns.crc32 = crc32

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64decode(s)
    s = s:gsub("=", "")
    local out, acc, bits = {}, 0, 0
    for i = 1, #s do
        local v = B64:find(s:sub(i, i), 1, true)
        if not v then return nil end
        acc = acc * 64 + (v - 1); bits = bits + 6
        if bits >= 8 then
            bits = bits - 8
            local p = 2 ^ bits
            out[#out + 1] = string.char(math.floor(acc / p))
            acc = acc % p
        end
    end
    return table.concat(out)
end

local function cpbytes(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64) end
    return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64, 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

-- JSON decoder; errors are raised (caller pcalls).
local ESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
local function jdecode(s)
    local pos = 1
    local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
    local val
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local c = s:sub(pos, pos)
            if c == "" then error("eos") end
            if c == '"' then pos = pos + 1; return table.concat(out) end
            if c == "\\" then
                local e = s:sub(pos + 1, pos + 1)
                if e == "u" then
                    local cp = tonumber(s:sub(pos + 2, pos + 5), 16) or error("u")
                    pos = pos + 6
                    if cp >= 0xD800 and cp < 0xDC00 and s:sub(pos, pos + 1) == "\\u" then
                        local lo = tonumber(s:sub(pos + 2, pos + 5), 16) or error("u")
                        cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00); pos = pos + 6
                    end
                    out[#out + 1] = cpbytes(cp)
                else
                    out[#out + 1] = ESC[e] or error("esc"); pos = pos + 2
                end
            else out[#out + 1] = c; pos = pos + 1 end
        end
    end
    function val(depth)
        if depth > 12 then error("deep") end
        ws()
        local c = s:sub(pos, pos)
        if c == "{" then
            local t = {}; pos = pos + 1; ws()
            if s:sub(pos, pos) == "}" then pos = pos + 1; return t end
            while true do
                ws(); if s:sub(pos, pos) ~= '"' then error("key") end
                local k = str(); ws()
                if s:sub(pos, pos) ~= ":" then error(":") end
                pos = pos + 1; t[k] = val(depth + 1); ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "}" then return t elseif d ~= "," then error(",") end
            end
        elseif c == "[" then
            local t = {}; pos = pos + 1; ws()
            if s:sub(pos, pos) == "]" then pos = pos + 1; return t end
            local i = 0 -- explicit index: a JSON null keeps its position (t[#t + 1] = nil would shift later elements)
            while true do
                i = i + 1; t[i] = val(depth + 1); ws()
                local d = s:sub(pos, pos); pos = pos + 1
                if d == "]" then return t elseif d ~= "," then error(",") end
            end
        elseif c == '"' then return str()
        elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        else
            local n = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
            if not n or n == "" then error("val") end
            pos = pos + #n; return tonumber(n) or error("num")
        end
    end
    local v = val(0); ws()
    if pos <= #s then error("trailing") end
    return v
end

local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function uint(v) return num(v) and v >= 0 and v == math.floor(v) and v or nil end -- ids: finite whole numbers
local function pint(v) return uint(v) and v > 0 and v or nil end -- item ids, levels: also > 0
local function str(v, max) return type(v) == "string" and v:sub(1, max) or nil end
-- shown text: "|" in pasted names would render as a WoW escape sequence; punctuation the game fonts cannot draw (dashes, curly
-- quotes, arrows) becomes ASCII (Theme.lua ns.Plain)
local function shown(v, max)
    v = str(v, max)
    if v and ns.Plain then v = ns.Plain(v) end
    return v and (v:gsub("|", "||"))
end

-- Rebuild a bounded, type-checked plan from decoded JSON.
local function clean(p)
    if type(p) ~= "table" or p.v ~= 1 or type(p.meta) ~= "table" then return nil end
    local out = { v = 1, set = {}, top = {}, drops = {}, runs = {},
        -- simDps: the site's last Simulate DPS (Fights.lua compares your real fights with it)
        meta = { char = shown(p.meta.char, 64) or "?", spec = shown(p.meta.spec, 64), at = shown(p.meta.at, 32),
            simDps = num(p.meta.simDps) and p.meta.simDps > 0 and p.meta.simDps < 1e6 and p.meta.simDps or nil },
        pawn = str(p.pawn, CAPS.pawn), names = { zone = {}, npc = {}, token = {} } }
    for src, dst in pairs({ z = "zone", n = "npc", t = "token" }) do
        local n = 0
        for k, name in pairs(type(p.names) == "table" and type(p.names[src]) == "table" and p.names[src] or {}) do
            local id = pint(tonumber(k))
            if n >= CAPS.names then break end
            if id and type(name) == "string" then out.names[dst][id] = shown(name, 64); n = n + 1 end
        end
    end
    local n = 0
    for k, id in pairs(type(p.set) == "table" and p.set or {}) do
        if n >= CAPS.slots then break end
        if type(k) == "string" and pint(id) then out.set[k:sub(1, 24)] = id; n = n + 1 end
    end
    n = 0
    for k, list in pairs(type(p.top) == "table" and p.top or {}) do
        if n >= CAPS.slots then break end
        if type(k) == "string" and type(list) == "table" then
            local l = {}
            for i = 1, math.min(#list, CAPS.top) do
                local e = list[i]
                if type(e) == "table" and pint(e[1]) then -- e[3] = reqLvl of a "soon" item (nil/0: none); e[4] = two-hander flag
                    l[#l + 1] = { e[1], num(e[2]) or 0, pint(e[3]), (e[4] == true or e[4] == 1) or nil }
                end
            end
            out.top[k:sub(1, 24)] = l; n = n + 1
        end
    end
    for i = 1, math.min(type(p.drops) == "table" and #p.drops or 0, CAPS.drops) do
        local d = p.drops[i]
        if type(d) == "table" and pint(d[1]) and uint(d[2]) then out.drops[#out.drops + 1] = { d[1], d[2], uint(d[3]) or 0, num(d[4]) or -1, pint(d[5]) } end -- d[5] = token item id (quest turn-in piece)
    end
    -- optional (docs/addon-strings.md): recommended talents, and named BiS lists (phases, pre-BiS) beside `set`
    if type(p.talents) == "string" and #p.talents <= 80 and p.talents:match("^[0-5]*%-?[0-5]*%-?[0-5]*$") then out.talents = p.talents end
    out.bis = {}
    for i = 1, math.min(type(p.bis) == "table" and #p.bis or 0, CAPS.bis) do
        local b = p.bis[i]
        if type(b) == "table" and type(b.s) == "table" then
            local set, n = {}, 0
            for k, id in pairs(b.s) do
                if n < CAPS.slots and type(k) == "string" and pint(id) then set[k:sub(1, 24)] = id; n = n + 1 end
            end
            out.bis[#out.bis + 1] = { name = shown(b.n, 32) or ("List " .. i), set = set }
        end
    end
    -- optional: the sim's gain of each candidate over the worn gear (% of the worn gear's dps/hps/tps), the worn ids it was measured on
    local up, nu = {}, 0
    for k, v in pairs(type(p.up) == "table" and p.up or {}) do
        if nu >= CAPS.up then break end
        local id = pint(tonumber(k))
        if id and num(v) and v > -100 and v < 1000 then up[id] = v; nu = nu + 1 end
    end
    if nu > 0 then
        out.up, out.upWorn = up, {}
        for i = 1, math.min(type(p.upWorn) == "table" and #p.upWorn or 0, CAPS.upWorn) do if pint(p.upWorn[i]) then out.upWorn[#out.upWorn + 1] = p.upWorn[i] end end
        local m = p.meta.metric
        out.meta.metric = (m == "dps" or m == "hps" or m == "tps") and m or "dps"
    end
    for i = 1, math.min(type(p.runs) == "table" and #p.runs or 0, CAPS.runs) do
        local r = p.runs[i]
        if type(r) == "table" and uint(r[1]) then out.runs[#out.runs + 1] = { r[1], num(r[2]) or 0 } end
    end
    return out
end

local BAD = L["Invalid plan string: copy the whole plan string (TSIM-PLAN1) from wowsim.torpor.dk again"]

local function b64encode(s)
    local out = {}
    for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local q1, q2, q3, q4 = math.floor(n / 262144), math.floor(n / 4096) % 64, math.floor(n / 64) % 64, n % 64
        out[#out + 1] = B64:sub(q1 + 1, q1 + 1) .. B64:sub(q2 + 1, q2 + 1) .. (b and B64:sub(q3 + 1, q3 + 1) or "=") .. (c and B64:sub(q4 + 1, q4 + 1) or "=")
    end
    return table.concat(out)
end

-- "<PREFIX>:" .. base64(json) .. "." .. crc32hex(json): the shape of every string the addon writes (docs/addon-strings.md;
-- the site's decodeAddon checks the CRC of the JSON bytes)
function ns.PackString(prefix, json)
    return prefix .. ":" .. b64encode(json) .. "." .. string.format("%08x", crc32(json))
end

-- -> json, prefix | nil, error. prefixes: accepted prefixes (e.g. {"TSIM-RAID1"}); max: longest accepted string.
function ns.UnpackString(s, prefixes, max)
    if type(s) ~= "string" then return nil, L["Not a TorporSim string"] end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if #s > (max or 4194304) then return nil, L["The string is too long"] end
    -- standard base64 only (no "-"/"_", no whitespace inside), 8 hex digits: the same rules as site/plan-export.js decodeAddon
    local prefix, body, crc = s:match("^([%w%-]+):([%w+/]*=?=?)%.(%x%x%x%x%x%x%x%x)$")
    local known = false
    for _, p in ipairs(prefixes) do if p == prefix then known = true end end
    if not known then return nil, L["Not a TorporSim string"] end
    if not bit then return nil, L["The client has no bit library"] end
    local json = b64decode(body)
    if not json then return nil, L["Not a TorporSim string"] end
    local want = tonumber(crc, 16)
    if want ~= crc32(body) and want ~= crc32(json) then return nil, L["Checksum mismatch: the string is damaged, copy it again"] end
    if ns.Relay and ns.Relay.PickupJson then pcall(ns.Relay.PickupJson, json) end -- the site's optional "rk" relay key
    return json, prefix
end
ns.JsonDecode = function(json) return jdecode(json) end -- raises on bad JSON

-- plan string from the site: "TSIM-PLAN1:" (new name) or "TSIM1:" (old name), same payload
function ns.DecodePlan(s)
    if type(s) ~= "string" then return nil, BAD end
    local json, err = ns.UnpackString(s, { "TSIM-PLAN1", "TSIM1" }, MAX_STRING)
    if not json then
        if err == L["The string is too long"] then return nil, L["The plan string is too long"] end
        if err == L["Not a TorporSim string"] then return nil, BAD end
        return nil, err
    end
    local ok, p = pcall(jdecode, json)
    p = ok and clean(p) or nil
    if not p then return nil, BAD end
    return p
end

-- class token of a plan: the Pawn string's Class=, else the class importing it ("?" when unknown)
function ns.PlanClass(p)
    local LV = ns.Level
    local c = LV and LV.ParsePawn and select(2, LV.ParsePawn(p and p.pawn))
    if c and c ~= "" then return c end
    local pc = LV and LV.PlayerClass and LV.PlayerClass()
    return pc and pc ~= "" and pc or "?"
end

-- old saves keyed db.plans by spec name only ("Holy" of a priest and a paladin collided): rekey as class:spec
function ns.MigratePlans(db)
    if type(db) ~= "table" or type(db.plans) ~= "table" then return end
    local old = {}
    for k, p in pairs(db.plans) do if type(k) == "string" and not k:find(":", 1, true) and type(p) == "table" then old[#old + 1] = k end end
    for _, k in ipairs(old) do
        local nk = ns.PlanClass(db.plans[k]) .. ":" .. k
        if db.plans[nk] == nil then db.plans[nk] = db.plans[k] end
        db.plans[k] = nil
    end
end

function ns.ImportPlan(s)
    if type(s) == "string" and s:find("^%s*TS1%-FARM:") then -- 4.20 (F072): shared farm counts, preview first (TS1.Farm*)
        return ns.TS1.ImportFarm(s)
    end
    if type(s) == "string" and s:find("^%s*TS1:") then -- 4.20 (F072): a signed site payload, applied without /reload
        return ns.TS1.ImportSigned(s)
    end
    if type(s) == "string" and s:find("^%s*TSBIS%d+;") then -- 4.20: a shared BiS list (BiS.lua)
        if not (ns.BiS and ns.BiS.Import) then return false, L["Not loaded"] end
        local id, err = ns.BiS.Import(s)
        if not id then return false, err end
        return true, string.format(L["BiS list added: %s"], ns.BiS.Get(id).name)
    end
    if type(s) == "string" and s:find("^%s*TSIM%-QUEUE1:") and ns.Queue then return ns.Queue.Import(s) end -- craft queue (Queue.lua)
    if type(s) == "string" and s:find("^%s*TSIM%-RUN1:") then -- a shared run to compare against (RunShare.lua; opt-in)
        if not ns.RunShare then return false, L["Not loaded"] end
        return ns.RunShare.Import(s)
    end
    if type(s) == "string" and s:find("^%s*/[wW][aA][yY]%s") then -- /way lines (John's Copy /way, TomTom-style): paste steps (Pin.lua)
        if not ns.Pin then return false, L["Not loaded"] end
        local n, msg = ns.Pin.Paste(s)
        return n > 0, msg
    end
    if type(s) == "string" and s:find("^%s*TSIM%-GUIDE1:") then -- a John guide (Guide.lua)
        if not ns.Guide then return false, L["Not loaded"] end
        local ok, done, msg = pcall(ns.Guide.Import, s)
        if not ok then return false, L["Invalid guide string: copy the whole guide string (TSIM-GUIDE1) again"] end
        return done, msg
    end
    local ok, p, msg = pcall(ns.DecodePlan, s)
    if not ok then return false, BAD end
    if not p then return false, msg end
    local slots, drops = 0, #p.drops
    for _ in pairs(p.set) do slots = slots + 1 end
    _G.TorporSimDB = _G.TorporSimDB or {}
    local db = _G.TorporSimDB
    db.plan = p
    -- every class+spec's latest plan is kept for the BiS tab (key "shaman:Enhancement", at most CAPS.plans)
    if type(db.plans) ~= "table" then db.plans = {} end
    local key, n = ns.PlanClass(p) .. ":" .. (p.meta.spec or "?"), 0
    for _ in pairs(db.plans) do n = n + 1 end
    if db.plans[key] or n < CAPS.plans then db.plans[key] = p end
    ns.Names = p.names
    if ns.Fire then ns.Fire("PLAN") end
    return true, string.format(L["Plan for %s imported: %d slots, %d drops"], p.meta.char, slots, drops)
end

---------------------------------------------------------------- TS1: signed pasted payloads (F072), applied without /reload
-- "TS1:" <fp> "." <sig base64url> "." <json base64url>: the payload shape of Updates.lua, but its own signature domain, so a
-- signed site update can never be replayed as a paste (and the other way round). The fingerprint must be one of SiteKey.lua's
-- keys (Updates.Keys), the Ed25519 signature (Ed25519.lua) is checked out of combat before anything is read, nothing is applied
-- on a bad or missing signature. Signed json = {"v":1,"id":"<id>","ts":<unix s>,"kind":"waypoints|shopping|srs|gear|orders","d":{...}}.
-- "TS1-FARM:" is the one unsigned kind (counts a player shares between own accounts): ns.PackString framing + CRC, counts only,
-- previewed before it applies, one import per hash, Remove backs it out exactly. A signed kind never takes the unsigned way.
local TS1 = {}
ns.TS1 = TS1
TS1.DOMAIN = "TSIM-TS1\n"
TS1.MAX_PAYLOAD = 16000
TS1.MAX_FARM = 262144 -- chars of a farm string (counts of 200 mobs); what is kept is capped again
TS1.MAX_AGE = 30 * 86400
TS1.KINDS = { waypoints = true, shopping = true, srs = true, gear = true, orders = true }
TS1.CAPS = { points = 24, items = 50, qty = 9999, players = 40, raids = 3, sets = 20, claims = 60, seen = 64,
    mobs = 200, mobItems = 60, imports = 10, count = 1000000, name = 40 }
TS1.pending = nil

local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function wall() return (_G.time or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function sdb()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ts1) ~= "table" then d.ts1 = {} end
    if type(d.ts1.seen) ~= "table" then d.ts1.seen = {} end
    if type(d.ts1.srs) ~= "table" then d.ts1.srs = {} end
    if type(d.farmImports) ~= "table" then d.farmImports = {} end
    return d
end
-- pasted text shown or stored: no colour/link/texture escapes, no pipes, no control bytes (a plain string, never markup)
local function plain(v, max, min)
    if type(v) ~= "string" then return nil end
    v = v:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|", ""):gsub("[%z\1-\31\127]", "")
    if ns.Plain then v = ns.Plain(v) end
    v = v:sub(1, max or 40)
    if #v < (min or 1) then return nil end
    return v
end
TS1.plain = plain
local function pint(v) v = uint(v); if v and v >= 1 and v <= 2147483647 then return v end end -- ids: below 2^31
local function qty(v, hi) v = uint(v); if v and v >= 1 and v <= hi then return v end end

-- the kinds: each cleans d (bounded, typed) and applies it. -> message | nil, why
local apply = {}
function apply.waypoints(d)
    local pts = {}
    for _, q in ipairs(type(d.points) == "table" and d.points or {}) do
        if #pts >= TS1.CAPS.points then break end
        local zone, x, y = type(q) == "table" and plain(q.zone, 60), type(q) == "table" and num(q.x), type(q) == "table" and num(q.y)
        if zone and x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then
            pts[#pts + 1] = { zone = zone, x = x, y = y, label = plain(q.label, 60) or "" }
        end
    end
    if #pts == 0 then return nil, "no points" end
    if not (ns.Marks and ns.Marks.Set) then return nil, "Not loaded" end
    local n = ns.Marks.Set(pts, false)
    return string.format(L["%d waypoint(s) marked"], tonumber(n) or 0)
end
function apply.shopping(d)
    local list = {}
    for _, e in ipairs(type(d.items) == "table" and d.items or {}) do
        if #list >= TS1.CAPS.items then break end
        local id, q = type(e) == "table" and pint(e[1]), type(e) == "table" and qty(e[2], TS1.CAPS.qty)
        if id and q then list[#list + 1] = { id, q } end
    end
    if #list == 0 then return nil, "no items" end
    if not (ns.Shop and ns.Shop.Add and ns.Shop.Lines) then return nil, "Not loaded" end
    local lines, n = ns.Shop.Lines(), 0
    for _, e in ipairs(list) do if ns.Shop.Add(lines, e[1], e[2], "manual") then n = n + 1 end end
    if ns.Shop.Changed then pcall(ns.Shop.Changed) end
    return string.format(L["%d item(s) on the shopping list"], n)
end
function apply.srs(d) -- soft reserves of one raid: { raid, list = { {who, item} } }; the newest CAPS.raids raids are kept
    local raid = plain(d.raid, 40)
    if not raid then return nil, "no raid" end
    local list = {}
    for _, e in ipairs(type(d.list) == "table" and d.list or {}) do
        if #list >= TS1.CAPS.players then break end
        local who, id = type(e) == "table" and plain(e[1], 24), type(e) == "table" and pint(e[2])
        if who and id then list[#list + 1] = { who, id } end
    end
    if #list == 0 then return nil, "no reserves" end
    local store = sdb().ts1.srs
    local at = wall()
    for i = #store, 1, -1 do if store[i].raid == raid then table.remove(store, i) end end
    store[#store + 1] = { raid = raid, at = at, list = list }
    while #store > TS1.CAPS.raids do table.remove(store, 1) end
    return string.format(L["%d reserve(s) for %s"], #list, raid)
end
function apply.gear(d) -- gear presets: { sets = { {name, spec, items = { [slot] = item }} } }, saved like Gear Sets
    if not (ns.GearSets and ns.GearSets.All) then return nil, "Not loaded" end
    local all, n = ns.GearSets.All(), 0
    for _, s in ipairs(type(d.sets) == "table" and d.sets or {}) do
        if n >= 5 then break end
        local name, spec = type(s) == "table" and plain(s.name, 32), type(s) == "table" and (plain(s.spec, 24) or "?")
        local items, k = {}, 0
        for slot, id in pairs(type(s) == "table" and type(s.items) == "table" and s.items or {}) do
            slot = tonumber(slot)
            if slot and slot >= 1 and slot <= 19 and slot == math.floor(slot) and pint(id) and k < 19 then items[slot] = id; k = k + 1 end
        end
        if name and k > 0 then
            local replaced = false
            for _, x in ipairs(all) do if x.name == name and x.spec == spec then x.items = items; replaced = true end end
            if not replaced and #all < TS1.CAPS.sets then all[#all + 1] = { name = name, spec = spec, items = items }; replaced = true end
            if replaced then n = n + 1 end
        end
    end
    if n == 0 then return nil, "no sets" end
    return string.format(L["%d gear set(s) saved"], n)
end
function apply.orders(d) -- claims of a loaded order: { orderId, claims = { {from, itemId, qty, copperEach} } }
    local oid = type(d.orderId) == "number" and tostring(d.orderId) or plain(d.orderId, 24)
    local store = _G.TorporSimCharDB and _G.TorporSimCharDB.orders
    local o = oid and type(store) == "table" and store[oid]
    if type(o) ~= "table" then return nil, "order not loaded" end
    local claims = {}
    for _, c in ipairs(type(d.claims) == "table" and d.claims or {}) do
        if #claims >= TS1.CAPS.claims then break end
        local from, id, q = type(c) == "table" and plain(c.from, 24), type(c) == "table" and pint(c.itemId), type(c) == "table" and qty(c.qty, TS1.CAPS.qty)
        if from and id and q then claims[#claims + 1] = { from = from, itemId = id, qty = q, copperEach = uint(c.copperEach) } end
    end
    if #claims == 0 then return nil, "no claims" end
    o.claims = claims
    if ns.Orders and ns.Orders.Changed then pcall(ns.Orders.Changed) end
    return string.format(L["%d claim(s) on order %s"], #claims, oid)
end

local function remember(id, ts)
    local seen, n, oldest = sdb().ts1.seen, 0, nil
    seen[id] = ts
    for k, t in pairs(seen) do n = n + 1; if not oldest or t < seen[oldest] then oldest = k end end
    if n > TS1.CAPS.seen and oldest then seen[oldest] = nil end
end

-- the verified message m -> ok, message
local function applyMessage(m)
    if type(m) ~= "table" or m.v ~= 1 then return false, L["Not a TorporSim string"] end
    if type(m.id) ~= "string" or #m.id < 1 or #m.id > 40 or not m.id:find("^[%w%-_%.]+$") then return false, L["Not a TorporSim string"] end
    local t = wall()
    if type(m.ts) ~= "number" or m.ts ~= m.ts or m.ts < 1e9 or m.ts > t + 2 * 86400 then return false, L["The string has a bad time stamp"] end
    if m.ts < t - TS1.MAX_AGE then return false, L["The string is too old: make a new one"] end
    if type(m.kind) ~= "string" or not TS1.KINDS[m.kind] or type(m.d) ~= "table" then return false, L["Not a TorporSim string"] end
    if sdb().ts1.seen[m.id] then return false, L["Already applied"] end
    local okc, msg, why = pcall(apply[m.kind], m.d) -- a bad client call inside never leaves a half-read paste raising
    if not okc then return false, L["Could not apply it"] end
    if not msg then return false, why and L[why] or why end
    remember(m.id, m.ts)
    return true, msg
end

-- text -> true, "checking" (async: the result is said when the signature is checked) | true, result (finished at once) | false, why
function TS1.ImportSigned(text)
    local U, Ed = ns.Updates, ns.Ed25519
    if type(text) ~= "string" or not (U and U.Keys and Ed and ns.Crypto) then return false, L["Not loaded"] end
    local payload = text:gsub("^%s+", ""):gsub("%s+$", ""):match("^TS1:(.*)$")
    if not payload or #payload > TS1.MAX_PAYLOAD then return false, L["Not a TorporSim string"] end
    local fp, sigb, jb = payload:match("^(%x+)%.([%w%-_]+)%.([%w%-_]+)$")
    if not fp then return false, L["Not a TorporSim string"] end
    local pk = U.Keys()[fp:lower()]
    if not pk then return false, L["Signed with a key this addon does not know"] end
    local sig, json = Ed.FromB64(sigb), Ed.FromB64(jb)
    if not sig or #sig ~= 64 or not json or #json > 12000 then return false, L["Not a TorporSim string"] end
    if inCombat() then return false, L["Not in combat: paste it again after the fight"] end
    local done, final, async = false, nil, false
    local function finish(ok, res)
        local good, msg
        if ok and res == true and inCombat() then
            good, msg = false, L["Not in combat: paste it again after the fight"]
        elseif ok and res == true then
            local okj, m = pcall(jdecode, json)
            if okj then good, msg = applyMessage(m) else good, msg = false, L["Not a TorporSim string"] end
        else good, msg = false, L["The signature does not check: nothing was applied"] end
        done, final = true, { good, msg }
        if async then say(msg) end
    end
    local queued = Ed.Run(function() return Ed.Verify(pk, TS1.DOMAIN .. json, sig) end, finish)
    if not queued then return false, L["Busy: try again in a moment"] end
    if done then return final[1], final[2] end
    async = true
    return true, L["Checking the signature..."]
end

---------------------------------------------------------------- the unsigned "farm" kind: counts only, preview, idempotent, exact Remove
-- json {"v":1,"kind":"farm","d":{"m":{ "<mob>": {"k": kills, "i": {"<itemId>": qty}} }}}
local function farmClean(p)
    if type(p) ~= "table" or p.v ~= 1 or p.kind ~= "farm" or type(p.d) ~= "table" or type(p.d.m) ~= "table" then return nil end
    local C, out, n = TS1.CAPS, {}, 0
    local names = {}
    for name in pairs(p.d.m) do if type(name) == "string" then names[#names + 1] = name end end
    table.sort(names) -- the same string always keeps the same mobs when it is over the cap
    for _, name in ipairs(names) do
        if n >= C.mobs then break end
        local e, mob = p.d.m[name], plain(name, C.name)
        if mob and type(e) == "table" then
            local rec, items, k = { k = uint(e.k) and math.min(e.k, C.count) or 0, i = {} }, 0, nil
            local ids = {}
            for id in pairs(type(e.i) == "table" and e.i or {}) do if pint(tonumber(id)) then ids[#ids + 1] = tonumber(id) end end
            table.sort(ids)
            for _, id in ipairs(ids) do
                if items >= C.mobItems then break end
                local q = uint(e.i[tostring(id)]) or uint(e.i[id])
                if q and q > 0 then rec.i[id] = math.min(q, C.count); items = items + 1 end
            end
            if rec.k > 0 or items > 0 then
                if out[mob] then -- two names that clean to the same text: counts add
                    out[mob].k = math.min(out[mob].k + rec.k, C.count)
                    for id, q in pairs(rec.i) do out[mob].i[id] = math.min((out[mob].i[id] or 0) + q, C.count) end
                else out[mob] = rec; n = n + 1 end
            end
        end
    end
    return n > 0 and out or nil
end

local function hashOf(json)
    local Cr, Ed = ns.Crypto, ns.Ed25519
    if Cr and Cr.sha256 and Ed and Ed.ToHex then return Ed.ToHex(Cr.sha256(json)):sub(1, 16) end
    return string.format("%08x%x", crc32(json), #json)
end

local function totals(m)
    local mobs, kills, items = 0, 0, 0
    for _, r in pairs(m) do
        mobs, kills = mobs + 1, kills + r.k
        for _, q in pairs(r.i) do items = items + q end
    end
    return mobs, kills, items
end

-- the string a player copies from another account: counts only. src: { [mob] = {k, i = {[item] = qty}} } (farmLoot's shape)
function TS1.FarmString(src)
    local m, n = {}, 0
    local names = {}
    for name, r in pairs(type(src) == "table" and src or {}) do if type(name) == "string" and type(r) == "table" then names[#names + 1] = name end end
    table.sort(names)
    for _, name in ipairs(names) do
        if n >= TS1.CAPS.mobs then break end
        local r, e = src[name], { k = uint(src[name].k) or 0, i = {} }
        local ids = {}
        for id, q in pairs(type(r.i) == "table" and r.i or {}) do if pint(tonumber(id)) and uint(q) and q > 0 then ids[#ids + 1] = tonumber(id) end end
        table.sort(ids)
        for i = 1, math.min(#ids, TS1.CAPS.mobItems) do e.i[tostring(ids[i])] = r.i[ids[i]] or r.i[tostring(ids[i])] end
        if e.k > 0 or next(e.i) then m[name] = e; n = n + 1 end
    end
    return ns.PackString("TS1-FARM", ns.Json.encode({ v = 1, kind = "farm", d = { m = m } }))
end

-- first paste: the preview (what it adds); the same text pasted again while the preview stands applies it. A string already imported adds nothing.
function TS1.ImportFarm(text)
    local json, err = ns.UnpackString(text, { "TS1-FARM" }, TS1.MAX_FARM)
    if not json then return false, err end
    local ok, p = pcall(jdecode, json)
    local m = ok and farmClean(p)
    if not m then return false, L["Not a TorporSim string"] end
    local hash, d = hashOf(json), sdb()
    if d.farmImports[hash] then TS1.pending = nil; return false, L["Already imported: it adds nothing"] end
    local mobs, kills, items = totals(m)
    if TS1.pending and TS1.pending.hash == hash then return TS1.ApplyFarm() end
    TS1.pending = { hash = hash, m = m }
    return true, string.format(L["Preview: %.0f mob(s), %.0f kill(s), %.0f item(s). Paste the same string again to add them"], mobs, kills, items)
end

function TS1.Pending() return TS1.pending end

function TS1.ApplyFarm()
    local pend, d = TS1.pending, sdb()
    if not pend then return false, L["Nothing to apply: paste a farm string first"] end
    TS1.pending = nil
    if d.farmImports[pend.hash] then return false, L["Already imported: it adds nothing"] end
    local count = 0
    for _ in pairs(d.farmImports) do count = count + 1 end
    if count >= TS1.CAPS.imports then return false, L["Too many imports: remove one first"] end
    -- imported counts live in farmImports only: farmLoot (and so every "your data" check, the 20-kill unlock, the guild share) stays own kills
    local imp = { at = wall(), m = {} }
    for mob, r in pairs(pend.m) do
        local e = { k = r.k, i = {} }
        for id, q in pairs(r.i) do e.i[id] = q end
        imp.m[mob] = e
    end
    d.farmImports[pend.hash] = imp
    local mobs, kills, items = totals(imp.m)
    if ns.Fire then pcall(ns.Fire, "FARM") end
    return true, string.format(L["Added %.0f mob(s), %.0f kill(s), %.0f item(s)"], mobs, kills, items)
end

-- backs one import out exactly (hash or a unique start of it): its record is dropped; own loot was never touched
function TS1.RemoveFarm(hash)
    local d = sdb()
    local key
    if type(hash) == "string" and hash ~= "" then
        if d.farmImports[hash] then key = hash
        else
            for k in pairs(d.farmImports) do
                if k:sub(1, #hash) == hash then if key then return false, L["More than one import starts like that"] end key = k end
            end
        end
    end
    if not key then return false, L["No such import"] end
    d.farmImports[key] = nil
    if ns.Fire then pcall(ns.Fire, "FARM") end
    return true, L["Import removed"]
end

-- imported counts of one mob across every import: kills, { [item] = qty } | nil. Shown only with an "includes imported" label, never as own data
function TS1.ImportedOf(mob)
    local k, items, any = 0, {}, false
    for _, imp in pairs(sdb().farmImports) do
        local e = imp.m[mob]
        if e then any = true; k = k + e.k; for id, q in pairs(e.i) do items[id] = (items[id] or 0) + q end end
    end
    if any then return k, items end
end

-- the imports, newest first: { { hash, at, mobs, kills, items } }
function TS1.FarmImports()
    local out = {}
    for h, imp in pairs(sdb().farmImports) do
        local mobs, kills, items = totals(imp.m)
        out[#out + 1] = { hash = h, at = imp.at, mobs = mobs, kills = kills, items = items }
    end
    table.sort(out, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.hash < b.hash end)
    return out
end

-- CSV: a cell that starts with = + - @ (or a tab / CR) gets a ' in front, so a sheet never reads it as a formula; quotes doubled
function TS1.CsvCell(v)
    v = tostring(v == nil and "" or v):gsub("[%z\1-\8\11\12\14-\31\127]", "")
    if v:find("^[=+%-@\t\r]") then v = "'" .. v end
    if v:find('[",\r\n]') then v = '"' .. v:gsub('"', '""') .. '"' end
    return v
end
-- rows of farmLoot (hidden mobs out): mob, kills, coin (copper), item id, qty
function TS1.FarmCsv(src, hidden) -- own record only: imported counts (farmImports) are not own data
    src = src or (_G.TorporSimDB and _G.TorporSimDB.farmLoot) or {}
    hidden = hidden or (_G.TorporSimDB and type(_G.TorporSimDB.farmHide) == "table" and _G.TorporSimDB.farmHide.mob) or {}
    local names = {}
    for name, r in pairs(src) do if type(name) == "string" and type(r) == "table" and not hidden[name] then names[#names + 1] = name end end
    table.sort(names)
    local out = { "mob,kills,copper,item,qty" }
    for _, name in ipairs(names) do
        if #out > 5000 then break end
        local r, ids = src[name], {}
        for id in pairs(type(r.i) == "table" and r.i or {}) do ids[#ids + 1] = tonumber(id) or 0 end
        table.sort(ids)
        local function row(item, q) out[#out + 1] = table.concat({ TS1.CsvCell(name), TS1.CsvCell(string.format("%.0f", tonumber(r.k) or 0)),
            TS1.CsvCell(string.format("%.0f", tonumber(r.c) or 0)), TS1.CsvCell(item), TS1.CsvCell(q) }, ",") end
        if #ids == 0 then row("", "") end
        for _, id in ipairs(ids) do
            if #out > 5000 then break end
            row(string.format("%.0f", id), string.format("%.0f", tonumber(r.i[id] or r.i[tostring(id)]) or 0))
        end
    end
    return table.concat(out, "\n")
end
-- into the copy box of John's window (select + Ctrl-C) when it is there; the text is returned either way
function TS1.CopyFarmCsv()
    local csv = TS1.FarmCsv()
    local J = ns.John
    local w = J and J.win
    if w and w.copy and w.copy.SetText then
        pcall(function() w.copy.value = csv; w.copy:SetText(csv) end)
        if J.ShowCopy then pcall(J.ShowCopy) end
    end
    return csv
end
