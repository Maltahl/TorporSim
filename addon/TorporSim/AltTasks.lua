-- TorporSim: F275 alt task list (spec naowh-loot-small section 2; interface ideas from blackthornes-butler: cross-character jobs, who can
-- act first, ignore until login, two-click clear, "do this now" card). A short list of what waits across your characters: profession
-- cooldowns that are ready (a shared timer, such as transmutes, is one row: "first + N more"), characters with mail waiting, and this
-- character's shopping list. Out of combat only; empty when off; one timer to the next due cooldown. It only reads Chars/Alts/Shop.
-- Owner-only: alt names, gold and mail stay in TorporSimDB.chars; John's tools (Tools.lua alttasks.*) answer with counts and booleans.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.AltTasks = A
A.ARM_SECONDS = 30
A.SHARE = 60 -- cooldowns ready within this many seconds of each other count as one shared timer

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, v = pcall(f, ...); if ok then return v end end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function now() return tonumber(pc(_G.time)) or 0 end
local function myKey() return ns.CharKey and ns.CharKey() or nil end
local function chars() local d = _G.TorporSimDB; return type(d) == "table" and type(d.chars) == "table" and d.chars or {} end
local function store()
    _G.TorporSimDB = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    d.altTasks = type(d.altTasks) == "table" and d.altTasks or {}
    d.altTasks.ignored = type(d.altTasks.ignored) == "table" and d.altTasks.ignored or {}
    return d.altTasks
end

function A.On()
    local S = ns.Settings
    return not (S and S.Get and S.Get("altTasks") == false)
end

-- letters with items or gold, or any letter listed under the mailbox location
local function mailWaiting(e, nowT)
    local n = 0
    for _, m in ipairs(type(e.mailIn) == "table" and e.mailIn or {}) do
        if type(m) == "table" and not ((tonumber(m.expiresAt) or 0) > 0 and tonumber(m.expiresAt) <= (nowT or 0)) and ((tonumber(m.items) or 0) > 0 or (tonumber(m.money) or 0) > 0) then n = n + 1 end
    end
    if n == 0 and type(e.loc) == "table" and type(e.loc.mail) == "table" and #e.loc.mail > 0 then n = #e.loc.mail end
    return n
end

-- ready cooldowns of e grouped by shared timer, soonest first: { { readyAt, ids, more } }
local function readyGroups(e, nowT)
    local ready = {}
    for id, r in pairs(type(e.cds) == "table" and e.cds or {}) do
        r = tonumber(r)
        if r and r <= nowT then ready[#ready + 1] = { id = id, at = r } end
    end
    table.sort(ready, function(a, b) if a.at ~= b.at then return a.at < b.at end return tostring(a.id) < tostring(b.id) end)
    local out = {}
    for _, c in ipairs(ready) do
        local g = out[#out]
        if g and c.at - g.readyAt <= A.SHARE then g.ids[#g.ids + 1] = c.id; g.more = g.more + 1
        else out[#out + 1] = { readyAt = c.at, ids = { c.id }, more = 0 } end
    end
    return out
end

-- -> rows: { kind = "cd" | "mail" | "shop", key, n, more, ids, readyAt, mine, now, logout }. Empty in combat or when off.
function A.Rows(nowT)
    if inCombat() or not A.On() then return {} end
    nowT = nowT or now()
    local me, ign, mine, other = myKey(), store().ignored, {}, {}
    local keys = {}
    for k, e in pairs(chars()) do if type(e) == "table" and not e.hidden then keys[#keys + 1] = k end end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local e = chars()[k]
        if not (ign[k] and k ~= me) then
            local dst = k == me and mine or other
            for _, g in ipairs(readyGroups(e, nowT)) do dst[#dst + 1] = { kind = "cd", key = k, ids = g.ids, more = g.more, readyAt = g.readyAt } end
            local mn = mailWaiting(e, nowT)
            if mn > 0 then dst[#dst + 1] = { kind = "mail", key = k, n = mn } end
        end
    end
    local S = ns.Shop
    local lines = S and S.Lines and S.Lines() or (type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB.shopping and _G.TorporSimCharDB.shopping.lines) or {}
    if me and #lines > 0 then mine[#mine + 1] = { kind = "shop", key = me, n = #lines } end
    local rows = {}
    for _, r in ipairs(mine) do r.mine = true; rows[#rows + 1] = r end
    for _, r in ipairs(other) do r.logout = true; rows[#rows + 1] = r end
    if rows[1] and rows[1].mine then rows[1].now = true end -- the "do this now" card
    return rows
end

-- seconds to the next cooldown that comes due (any character not ignored); nil when off, in combat or none pending
function A.NextDue(nowT)
    if inCombat() or not A.On() then return nil end
    nowT = nowT or now()
    local me, ign, best = myKey(), store().ignored, nil
    for k, e in pairs(chars()) do
        if type(e) == "table" and not e.hidden and not (ign[k] and k ~= me) then
            for _, r in pairs(type(e.cds) == "table" and e.cds or {}) do
                r = tonumber(r)
                if r and r > nowT and (not best or r < best) then best = r end
            end
        end
    end
    return best and (best - nowT) or nil
end

-- not asked again for a character until it logs in
function A.Ignore(k) if k then store().ignored[k] = true end end
function A.OnLogin(k) if k then store().ignored[k] = nil end end

-- two clicks: the first arms (30 s), the second clears a cooldown row's recipes from the store. Mail and shopping rows are not cleared
-- here (they clear when the mailbox is read / the list is emptied): -> "armed" | "cleared" | "ignore" (use Ignore) 
function A.Clear(row, nowT)
    if type(row) ~= "table" or row.kind ~= "cd" then return "ignore" end
    nowT = nowT or now()
    local sig = row.key .. ":" .. tostring(row.readyAt)
    local a = A.armed
    if a and a.sig == sig and nowT - a.t <= A.ARM_SECONDS then
        A.armed = nil
        local e = chars()[row.key]
        if type(e) == "table" and type(e.cds) == "table" then for _, id in ipairs(row.ids) do e.cds[id] = nil end end
        return "cleared"
    end
    A.armed = { sig = sig, t = nowT }
    return "armed"
end

-- one line of text for a row (local use only: it names the character)
function A.Label(row)
    local C, e = ns.Chars, chars()[row.key]
    local name = C and C.DisplayName and select(2, C.DisplayName(e or {}, row.key)) or tostring(row.key)
    name = tostring(name):match("^[^-]+") or name
    if row.kind == "cd" then
        local sp = _G.GetSpellInfo and pc(_G.GetSpellInfo, row.ids[1]) or nil
        local what = type(sp) == "string" and sp or L["Cooldown"]
        return string.format("%s: %s%s", name, what, row.more > 0 and string.format(L[" + %d more"], row.more) or "") .. L[" is ready"]
    elseif row.kind == "mail" then return string.format(L["%s: mail waiting"], name) end
    return string.format(L["Shopping list: %d items"], row.n)
end

-- counts for John (no names, no gold, no mail contents)
function A.Summary(nowT)
    local rows, s = A.Rows(nowT), { cd = 0, mail = 0, shop = 0, on = A.On() }
    for _, r in ipairs(rows) do
        if r.kind == "cd" then s.cd = s.cd + 1 elseif r.kind == "mail" then s.mail = s.mail + 1 else s.shop = s.shop + r.n end
    end
    return s
end

if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        f:SetScript("OnEvent", function() A.OnLogin(myKey()) end)
    end
end

return A
