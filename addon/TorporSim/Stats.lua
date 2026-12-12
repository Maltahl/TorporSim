-- TorporSim: lifetime statistics (F349; clean-room spec wow-forever-cleanroom/specs/irs-stats.md s3.1, s4, s10). Replaces Progress.lua's
-- old reader, which kept only what tonumber accepted and so lost every coin value, "--" and text record.
-- Reads a fixed ID list (StatsData.lua) with GetStatistic, which is not in the API ledger: every call is type-checked and pcall'd.
-- Entry = { n = number } or { text = escaped display text }; a missing value gets a reason in why[id]:
--   secret (unknown, never parsed), dash ("--": not tracked or never moved, not 0), none (no value sent), unreadable, hidden, nobuild.
-- History: TorporSimDB.statSheets = { v = 1, g = { [guid] = { capture, ... } } }, oldest first, 30 per character, one per 12 h visit.
-- Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Stats = S

local SCHEMA, CAP, VISIT, SHARE = 1, 30, 12 * 3600, 0.8
S.OTHERS = 100 -- inspected players kept (F352); the least recently read one goes first
local Y2100 = 4102444800
local GUID = "^Player%-%d+%-%x+$"
local session -- set when the saved schema is newer than ours: history lives for this session only and never overwrites it

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function call(f, ...)
    if type(f) ~= "function" then return end
    local r = { pcall(f, ...) }
    if r[1] then return unpack(r, 2) end
end

-- cut to max bytes without leaving half a UTF-8 character or half a "||" escape
local function cap(s, max)
    if #s <= max then return s end
    s = s:sub(1, max)
    local i = #s
    while i > 0 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
    local b = s:byte(i) or 0
    if b >= 0xC0 and #s - i + 1 < (b >= 0xF0 and 4 or b >= 0xE0 and 3 or 2) then s = s:sub(1, i - 1) end
    if #s:match("|*$") % 2 == 1 then s = s:sub(1, -2) end
    return s
end
-- "|" escaped so text never carries UI codes; idempotent (an already escaped "||" stays "||")
local function esc(s, max) return cap((s:gsub("||", "|"):gsub("|", "||")), max) end

-- "1234", "1,234" or "1.234" (groups of exactly three, one separator kind) -> number; a decimal point is never a fraction
local function int(s)
    if s:find("^%d+$") then return tonumber(s) end
    local sep = s:match("^%d%d?%d?([,.])")
    if not sep then return nil end
    local rest, k = s:gsub("^%d%d?%d?", "", 1):gsub("%" .. sep .. "%d%d%d", "")
    if rest ~= "" or k == 0 then return nil end
    return tonumber((s:gsub("%" .. sep, "")))
end

-- coin text (texture or atlas markup, or g/s/c letters) -> shaped, copper. Units gold, silver, copper in that order, silver and copper
-- 99 or less, nothing after; a coin-shaped answer that breaks a rule is unreadable, never 0.
local function unit(m) m = m:lower(); return m:find("gold") and "g" or m:find("silver") and "s" or m:find("copper") and "c" or "?" end
local RANK, MULT = { g = 3, s = 2, c = 1 }, { g = 10000, s = 100, c = 1 }
local function coins(s)
    local t = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local a, b
    t, a = t:gsub("|T(.-)|t", unit)
    t, b = t:gsub("|A(.-)|a", unit)
    t = t:gsub("^%s+", ""):gsub("%s+$", "")
    if a + b == 0 and not (t:find("^%d[%d,.]*%s*[gsc]%s") or t:find("^%d[%d,.]*%s*[gsc]$")) then return false end
    local total, last = 0, 4
    while t ~= "" do
        local num, u, rest = t:match("^(%d[%d,.]*)%s*([gsc?])%s*(.*)$")
        local v = num and RANK[u] and int(num)
        if not v or RANK[u] >= last or (u ~= "g" and v > 99) then return true, nil end
        last, total, t = RANK[u], total + v * MULT[u], rest
    end
    return true, total
end

-- one answer -> entry | nil, reason. kind (StatsData): r record / a average stay display text (never summed); m is only a hint.
function S.Parse(v, kind)
    if secret(v) then return nil, "secret" end
    if type(v) == "number" then if v == v and v >= 0 then return { n = v } end return nil, "unreadable" end
    if v == nil or v == "" then return nil, "none" end
    if type(v) ~= "string" then return nil, "unreadable" end
    local s = v:gsub("^%s+", ""):gsub("%s+$", "")
    if s == "--" or s == "-" then return nil, "dash" end
    local shaped, copper = coins(s)
    if shaped then if copper then return { n = copper } end return nil, "unreadable" end
    if kind == "r" or kind == "a" then return { text = esc(s, 200) } end
    local n = int(s)
    if n then return { n = n } end
    if s:find("%d") then return { text = esc(s, 400) } end
    return nil, "unreadable"
end

local function valid(id)
    local A = _G.C_AchievementInfo
    if type(A) ~= "table" or type(A.IsValidAchievement) ~= "function" then return true end
    local ok, r = pcall(A.IsValidAchievement, id)
    return not ok or secret(r) or r ~= false
end

-- one sheet read now (not saved): your own (GetStatistic) or, after the comparison request answered, the inspected player's
-- (GetComparisonStatistic: the own-only records and averages are skipped, the game answers them with the viewer's values).
-- nil when the getter is missing or the identity is hidden (a secret GUID is never saved).
local function readSheet(unit, get, own)
    local D = ns.StatsData
    if type(get) ~= "function" or type(D) ~= "table" then return nil end
    local guid = call(_G.UnitGUID, unit)
    if secret(guid) or type(guid) ~= "string" or not guid:find(GUID) then return nil end
    local function str(v) return not secret(v) and type(v) == "string" and v or nil end
    local _, build = call(_G.GetBuildInfo)
    local lv = call(_G.UnitLevel, unit)
    local c = { guid = guid, own = own or nil, at = tonumber((call(_G.GetServerTime))) or tonumber((call(_G.time))) or 0, build = tostring(build or ""),
        name = str(ns.UnitFullName and ns.UnitFullName(unit) or call(_G.UnitFullName, unit) or call(_G.UnitName, unit)),
        class = str((select(2, call(_G.UnitClass, unit)))), race = str((select(2, call(_G.UnitRace, unit)))),
        faction = str((call(_G.UnitFactionGroup, unit))), guild = str((call(_G.GetGuildInfo, unit))),
        level = not secret(lv) and tonumber(lv) or nil, e = {}, why = {}, avail = 0, answered = 0, total = 0 }
    for _, r in ipairs(D.ids) do
        local id = r[1]
        if not valid(id) then c.why[id] = "nobuild"
        elseif r[3] and not own then c.why[id] = "ownonly"
        else
            c.total = c.total + 1
            local ok, v, hidden = pcall(get, id)
            local e, why
            if not ok then why = "none"
            elseif hidden and not secret(hidden) then why = "hidden"
            else e, why = S.Parse(v, r[2]) end
            if e then c.e[id] = e; c.avail = c.avail + 1; c.answered = c.answered + 1
            else c.why[id] = why; if why == "dash" then c.answered = c.answered + 1 end end
        end
    end
    return c
end
function S.ReadOwn() return readSheet("player", _G.GetStatistic, true) end

local function db()
    if session then return session end
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local s = _G.TorporSimDB.statSheets
    if type(s) ~= "table" then s = { v = SCHEMA, g = {} }; _G.TorporSimDB.statSheets = s end
    if type(s.v) == "number" and s.v > SCHEMA then session = { v = SCHEMA, g = {} }; return session end
    if type(s.g) ~= "table" then s.g = {} end
    return s
end

-- captures of one character (default: you), oldest first; never nil
function S.History(guid)
    guid = guid or call(_G.UnitGUID, "player")
    local l = type(guid) == "string" and not secret(guid) and db().g[guid]
    return type(l) == "table" and l or {}
end

-- every saved character's captures { [guid] = list } (the session store when the saved schema is newer)
function S.All() return db().g end

-- -> true when written. Same time and build: no write. Within 12 h of the current visit's start: replaces the last capture.
function S.Store(c)
    local g = db().g
    local list = g[c.guid] or {}
    g[c.guid] = list
    local last = list[#list]
    if last and last.at == c.at and last.build == c.build then return false end
    if last and last.visit and c.at >= last.at and c.at - last.visit < VISIT then c.visit = last.visit; list[#list] = c
    else c.visit = c.at; list[#list + 1] = c end
    while #list > CAP do table.remove(list, 1) end
    if not c.own then -- inspected players: keep the S.OTHERS most recently read, so SavedVariables stay bounded
        local n, oldG, oldAt = 0
        for k, l in pairs(g) do
            local e = l[#l]
            if e and not e.own then n = n + 1; if not oldAt or (e.at or 0) < oldAt then oldG, oldAt = k, e.at or 0 end end
        end
        if n > S.OTHERS then g[oldG] = nil end
    end
    return true
end

-- your sheet, saved: never in combat, in an instance, off Forever (1.60.x) or below 80 % answered -> true | false, reason
function S.CaptureOwn()
    if call(_G.InCombatLockdown) then return false, "combat" end
    if call(_G.IsInInstance) then return false, "instance" end
    local v = call(_G.GetBuildInfo)
    if type(v) ~= "string" or not v:find("^1%.60%.") then return false, "client" end
    local c = S.ReadOwn()
    if not c then return false, "api" end
    if c.answered == 0 or c.answered < c.total * SHARE then return false, "partial" end
    return S.Store(c), "same"
end

-- saved data is untrusted: GUID shape, integer times up to 2100, level <= 1000, capped strings without control characters,
-- re-escaped text, no own-only entries on someone else's sheet, (time, build) duplicates out, sorted, 30 kept
local function whole(n, hi) return type(n) == "number" and n == math.floor(n) and n >= 0 and n <= hi and n or nil end
local function clean(s, max) return type(s) == "string" and cap((s:gsub("%c", "")), max) or nil end
local function sanitize(c, guid, ownOnly)
    local o = { guid = guid, at = c.at, visit = whole(c.visit, Y2100) or c.at, own = c.own == true or nil, level = whole(c.level, 1000),
        name = clean(c.name, 64), class = clean(c.class, 32), race = clean(c.race, 32), faction = clean(c.faction, 16), guild = clean(c.guild, 64),
        build = clean(c.build, 16), avail = whole(c.avail, 1e4), answered = whole(c.answered, 1e4), total = whole(c.total, 1e4), e = {}, why = {} }
    for id, x in pairs(type(c.e) == "table" and c.e or {}) do
        if type(id) == "number" and type(x) == "table" and not (ownOnly[id] and not o.own) then
            if type(x.n) == "number" and x.n >= 0 and x.n < 2 ^ 53 then o.e[id] = { n = x.n }
            elseif type(x.text) == "string" then o.e[id] = { text = esc(clean(x.text, 400), 400) } end
        end
    end
    for id, w in pairs(type(c.why) == "table" and c.why or {}) do
        if type(id) == "number" and type(w) == "string" and #w <= 16 then o.why[id] = w end
    end
    return o
end
function S.Load()
    session = nil
    local s = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.statSheets
    if type(s) ~= "table" then return end
    if type(s.v) == "number" and s.v > SCHEMA then session = { v = SCHEMA, g = {} }; return end
    local ownOnly = {}
    for _, r in ipairs(type(ns.StatsData) == "table" and ns.StatsData.ids or {}) do ownOnly[r[1]] = r[3] or nil end
    local out = {}
    for guid, list in pairs(type(s.g) == "table" and s.g or {}) do
        if type(guid) == "string" and guid:find(GUID) and type(list) == "table" then
            local keep, seen = {}, {}
            for _, c in ipairs(list) do
                local at = type(c) == "table" and whole(c.at, Y2100)
                local key = at and at .. "|" .. tostring(c.build)
                if key and not seen[key] then seen[key] = true; keep[#keep + 1] = sanitize(c, guid, ownOnly) end
            end
            table.sort(keep, function(a, b) return a.at < b.at end)
            while #keep > CAP do table.remove(keep, 1) end
            if #keep > 0 then out[guid] = keep end
        end
    end
    s.v, s.g = SCHEMA, out
end

-- "since last time": { [id] = gain } for numbers that grew. Baseline: the capture before `shown`, or (an unsaved read) the newest
-- older one. Text never; nothing while comparing with yourself (one row never shows three numbers).
function S.Delta(list, shown, opts)
    local out = {}
    if (opts and opts.compare) or type(shown) ~= "table" or type(list) ~= "table" then return out end
    local base, idx
    for i, c in ipairs(list) do if rawequal(c, shown) then idx = i end end
    if idx then base = list[idx - 1]
    else for i = #list, 1, -1 do if (list[i].at or 0) < (shown.at or 0) then base = list[i]; break end end end
    if not base then return out end
    for id, e in pairs(shown.e or {}) do
        local b = base.e and base.e[id]
        if type(e.n) == "number" and type(b) == "table" and type(b.n) == "number" and e.n > b.n then out[id] = e.n - b.n end
    end
    return out, base
end

local function group(n)
    local s, k = string.format("%.0f", n), 0
    repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
    return s
end
-- a gain as shown: +9,999 / +79.6k / +1.3m; money (kind "m") through Theme.Coin, from a gold up in whole gold
function S.Gain(n, kind)
    if kind == "m" then return "+" .. ns.Theme.Coin(n >= 10000 and math.floor(n / 10000) * 10000 or n) end
    if n >= 1e6 then return string.format("+%.1fm", n / 1e6) end
    if n >= 1e4 then return string.format("+%.1fk", n / 1e3) end
    return "+" .. group(n)
end
-- the legend's age: "+ since <age>"
function S.Since(secs)
    if secs < 60 then return "just now" end
    if secs < 3600 then return string.format("%.0f min", math.floor(secs / 60)) end
    if secs < 86400 then local h = math.floor(secs / 3600); return h == 1 and "1 hour" or string.format("%.0f hours", h) end
    if secs < 2 * 86400 then return "yesterday" end
    return string.format("%.0f days", math.floor(secs / 86400))
end

-- TSIM-CHAR1 progress.stats: { {id, n} | {id, text} } from a fresh read of your sheet; nil without the API
function S.ExportRows()
    local c = S.ReadOwn()
    if not c then return nil end
    local out = {}
    for _, r in ipairs(ns.StatsData.ids) do
        local e = c.e[r[1]]
        if e then out[#out + 1] = { id = r[1], n = e.n, text = e.text } end
    end
    return #out > 0 and out or nil
end

---------------------------------------------------------------- F348 probe helpers (Dump.lua part "stats", Diagnostics.lua /tsim bug)
-- the five statistics APIs (none but IsValidAchievement is in the API ledger) and the criteria-less boss statistics the probe logs
-- (spec s12.2: Hall of Thanes, Lyn, Cinder/Bolt/Snowtalon, Whitemane, the Stockade)
S.API = { "GetStatistic", "GetComparisonStatistic", "SetAchievementComparisonUnit", "ClearAchievementComparisonUnit", "C_AchievementInfo.IsValidAchievement" }
S.PROBE = { 63573, 63589, 63590, 63592, 63593, 6786, 15029 }
-- -> { [api] = type() of it }, checked (true when StatsData was built for this client build)
function S.Api()
    local out = {}
    for _, path in ipairs(S.API) do
        local v = _G
        for k in path:gmatch("[^.]+") do v = type(v) == "table" and v[k] or nil end
        out[path] = type(v)
    end
    local ver, build = call(_G.GetBuildInfo)
    local D = ns.StatsData
    return out, type(D) == "table" and D.build == tostring(ver) .. "." .. tostring(build)
end

---------------------------------------------------------------- F351 consent "stats"
-- the export's progress.statsGuild: may guild members see this character's statistics, does it count in guild totals (server: F350)
function S.GuildFlag() return ns.Consent and ns.Consent.Get("stats") or false end

---------------------------------------------------------------- F355 dungeon rows (spec s3.3, s6)
-- StatsData's instance row for a journal name: exact, else the instance a wing or variant name starts with ("Scarlet Monastery: Armory")
local function instRow(name)
    local D = ns.StatsData
    if type(name) ~= "string" or type(D) ~= "table" then return nil end
    local best
    for _, r in ipairs(D.inst) do
        if r[1] == name then return r end
        local rest = name:sub(#r[1] + 1)
        if name:sub(1, #r[1]) == r[1] and rest:find("^[:%s%-]") and (not best or #r[1] > #best[1]) then best = r end
    end
    return best
end
-- -> { inst, raid, tracked ("yes" | "probe" | "no"), n (best final-boss count from your newest saved sheet; only when tracked) } | nil
function S.Dungeon(name)
    local r = instRow(name)
    if not r then return nil end
    local out = { inst = r[1], raid = r[2], tracked = r[3] }
    if r[3] ~= "yes" then return out end -- probe and not-tracked rows never show a count
    local h = S.History()
    local c = h[#h]
    for _, id in ipairs(c and r[4] or {}) do
        local e = c.e and c.e[id]
        if e and type(e.n) == "number" and (not out.n or e.n > out.n) then out.n = e.n end
    end
    return out
end
-- the dungeon pane's line: the game's count beside our own run count (our logs never fill the game's count); nil = nothing to say
function S.DungeonLine(name, runs)
    local d = S.Dungeon(name)
    runs = tonumber(runs) or 0
    local ours = runs == 0 and "no runs" or runs == 1 and "1 run" or string.format("%.0f runs", runs)
    if not d then return runs > 0 and ("Our logs: " .. ours) or nil end
    local game
    if d.tracked == "no" then game = "not tracked by the game's statistics"
    elseif d.tracked == "probe" then game = "not tracked (probe: the counter may not move)"
    elseif d.n then game = (d.n == 1 and "1 final-boss kill" or string.format("%.0f final-boss kills", d.n)) .. (d.inst ~= name and (" (" .. d.inst .. ")") or "")
    else game = "no statistics saved yet" end
    return "Game's count: " .. game .. " - Our logs: " .. ours
end

---------------------------------------------------------------- F352 inspected sheet via the achievement comparison request (spec s3.2, s5)
-- One shared slot for the whole UI. One request in flight, 5 s between requests and 5 s after anyone else used the slot, a 15 s
-- deadline, no auto-retry, nothing in combat. Inspected sheets are saved here only: never exported, relayed or uploaded.
S.GAP, S.WAIT = 5, 15
-- why a request ended or was refused (the strip's status line)
S.MSG = { combat = "not in combat", unit = "no player to read", noapi = "this client has no statistics comparison",
    inspect = "can't inspect them: move closer", blizzard = "close the Achievements comparison first",
    unavailable = "unavailable, try again nearby", timeout = "no answer in 15 s: try again", target = "target changed",
    displaced = "another addon changed the request, try again", hidden = "their name is hidden right now", empty = "the game sent nothing",
    closed = "Inspect closed" }
local cmp = { lastAt = -1e9, backoff = -1e9 } -- pending = { unit, guid, by, at, sent, deadline }; held = we hold the slot
local function now() return tonumber((call(_G.GetTime))) or 0 end
local function blizzOpen() local f = _G.AchievementFrameComparison; return type(f) == "table" and f.IsShown and call(f.IsShown, f) and true or false end
local function apiOk()
    return cmp.hooked and type(_G.SetAchievementComparisonUnit) == "function" and type(_G.ClearAchievementComparisonUnit) == "function"
        and type(_G.GetComparisonStatistic) == "function"
end
-- the gate of s3.2.1, in order -> nil | reason
local function gate(unit, guid)
    if not (call(_G.UnitIsPlayer, unit) and guid) then return "unit" end
    if call(_G.InCombatLockdown) then return "combat" end
    if not apiOk() then return "noapi" end
    if not call(_G.CanInspect, unit) then return "inspect" end
    if blizzOpen() then return "blizzard" end
end
local function release()
    if not cmp.held then return end
    cmp.held, cmp.internal = false, true
    call(_G.ClearAchievementComparisonUnit)
    cmp.internal = false
end
local function finish(p, why, sheet, keepSlot)
    if cmp.pending ~= p then return end
    cmp.pending = nil
    if not keepSlot then release() end
    cmp.last = { guid = p.guid, unit = p.unit, why = why, sheet = sheet, at = now() }
    if S.OnCompare then pcall(S.OnCompare, p, why, sheet) end
end
local function guidOf(unit) local g = call(_G.UnitGUID, unit); return not secret(g) and type(g) == "string" and g:find(GUID) and g or nil end
local function send(p)
    if cmp.pending ~= p then return end
    local why = gate(p.unit, p.guid)
    if not why and guidOf(p.unit) ~= p.guid then why = "target" end
    if why then return finish(p, why) end
    cmp.internal = true
    local ok, r = pcall(_G.SetAchievementComparisonUnit, p.unit)
    cmp.internal = false
    cmp.lastAt = now()
    if not ok or r == false then return finish(p, "unavailable", nil, true) end
    cmp.held, p.sent, p.deadline = true, true, cmp.lastAt + S.WAIT
    local T = _G.C_Timer
    if type(T) == "table" and type(T.After) == "function" then T.After(S.WAIT, function() if cmp.pending == p then finish(p, "timeout") end end) end
    if S.OnCompare then pcall(S.OnCompare, p, "sent") end
end
-- ask for a player's sheet. by: "inspect" | "button" | "tool". delay: earliest start in seconds (Inspect: after the gear inspect).
-- -> true, "sent" | "queued" (secs) | "inflight" | "own" (your own sheet read at once, nothing sent)  or  false, reason
function S.Request(unit, by, delay)
    if call(_G.UnitIsUnit, unit, "player") then
        local c = S.ReadOwn()
        cmp.last = { guid = c and c.guid, unit = unit, why = not c and "noapi" or nil, sheet = c, at = now(), own = true }
        return c ~= nil, c and "own" or "noapi"
    end
    local guid = guidOf(unit)
    local p = cmp.pending
    if p and p.unit == unit and p.guid == guid then return true, "inflight", not p.sent and math.max(0, p.at - now()) or nil end
    local why = gate(unit, guid)
    if why then return false, why end
    if p then finish(p, "target") end
    local t = now()
    local at = math.max(t + (tonumber(delay) or 0), cmp.lastAt + S.GAP, cmp.backoff)
    p = { unit = unit, guid = guid, by = by, at = at }
    cmp.pending = p
    if at <= t then send(p); return cmp.pending == p, cmp.pending == p and "sent" or (cmp.last and cmp.last.why) end
    local T = _G.C_Timer
    if not (type(T) == "table" and type(T.After) == "function") then cmp.pending = nil; return false, "noapi" end
    T.After(at - t, function() send(p) end)
    return true, "queued", at - t
end
function S.Pending() return cmp.pending end
function S.LastCompare() return cmp.last end
function S.Cancel(why) if cmp.pending then finish(cmp.pending, why or "closed") end end
-- INSPECT_ACHIEVEMENT_READY(guid): only for the request we sent, before its deadline
function S.OnComparisonReady(guid)
    local p = cmp.pending
    if not p or not p.sent or secret(guid) or guid ~= p.guid then return end
    if now() > p.deadline then return finish(p, "timeout") end
    if guidOf(p.unit) ~= p.guid then return finish(p, "target") end
    local c = readSheet(p.unit, _G.GetComparisonStatistic, false)
    release()
    if not c then return finish(p, "hidden") end
    if c.answered == 0 then return finish(p, "empty") end
    S.Store(c)
    finish(p, nil, c)
end
-- someone else called the slot's set or clear: it is no longer ours. Back off, cancel ours, never release what isn't ours.
local function displaced()
    if cmp.internal then return end
    cmp.held, cmp.backoff = false, now() + S.GAP
    if cmp.pending then finish(cmp.pending, "displaced", nil, true) end
end
function S.InstallCompare()
    if cmp.hooked or type(_G.hooksecurefunc) ~= "function" then return cmp.hooked end
    if type(_G.SetAchievementComparisonUnit) ~= "function" or type(_G.ClearAchievementComparisonUnit) ~= "function" then return false end
    _G.hooksecurefunc("SetAchievementComparisonUnit", displaced)
    _G.hooksecurefunc("ClearAchievementComparisonUnit", displaced)
    cmp.hooked = true
    return true
end
-- the guard (s5): Blizzard's comparison frame subscribes to the ready event at load and errors on unrelated inspections. It hears the
-- event only while shown; its own scripts are kept (HookScript). Forever only, installed out of combat.
local function guard()
    local f = _G.AchievementFrameComparison
    if cmp.guarded or type(f) ~= "table" or type(f.HookScript) ~= "function" then return end
    local v = call(_G.GetBuildInfo)
    if type(v) ~= "string" or not v:find("^1%.60%.") then return end
    if call(_G.InCombatLockdown) then cmp.guardLater = true; return end
    cmp.guarded = true
    local E = "INSPECT_ACHIEVEMENT_READY"
    if not blizzOpen() then call(f.UnregisterEvent, f, E) end
    f:HookScript("OnShow", function(self) call(self.RegisterEvent, self, E) end)
    f:HookScript("OnHide", function(self) call(self.UnregisterEvent, self, E) end)
end

-- the inspect pane's Stats strip: their headline counters, then "you" (compare) or the gain since their last saved sheet
S.HEAD = { { 107, "Creatures killed" }, { 98, "Quests completed" }, { 60, "Deaths" }, { 588, "Honorable kills" },
    { 932, "Dungeons entered" }, { 333, "Gold looted" } }
S.WHY = { secret = "unknown right now", dash = "not tracked, or never moved", none = "no value yet", unreadable = "unreadable answer",
    hidden = "hidden by the game", nobuild = "this build doesn't have it", ownonly = "only shared for your own character" }
local KIND = {}
local function kindOf(id)
    if not next(KIND) then for _, r in ipairs(type(ns.StatsData) == "table" and ns.StatsData.ids or {}) do KIND[r[1]] = r[2] end end
    return KIND[id]
end
local function show(c, id)
    local e = c and c.e and c.e[id]
    if e and e.n then return kindOf(id) == "m" and ns.Theme.Coin(e.n) or group(e.n) end
    if e and e.text then return e.text end
    return "-", S.WHY[c and c.why and c.why[id] or "none"] or S.WHY.none
end
-- -> { { id, label, them, tip, you, gain } }. mine: your own sheet (compare on); without it, gains since their previous capture.
function S.Strip(sheet, mine)
    local d = not mine and S.Delta(S.History(sheet.guid), sheet) or {}
    local out = {}
    for _, h in ipairs(S.HEAD) do
        local them, tip = show(sheet, h[1])
        local r = { id = h[1], label = h[2], them = them, tip = tip }
        if mine then r.you = show(mine, h[1]) elseif d[h[1]] then r.gain = S.Gain(d[h[1]], kindOf(h[1])) end
        out[#out + 1] = r
    end
    return out
end
---------------------------------------------------------------- F356 the full sheet in the Characters view (spec s3.3, s10, s11)
-- overview groups by the statistic's category path (first match wins); boss kills become the Dungeons & Raids rows
S.GROUPS = {
    { "Combat", { "Combat", "Kills", "Kills > Creatures", "Deaths", "Deaths > World", "Deaths > Resurrection", "Deaths > Dungeons and Raids" } },
    { "Adventure", { "Quests", "Travel", "Social", "Character", "Character > Reputation", "Dungeons & Raids" } },
    { "PvP", { "Player vs. Player", "Player vs. Player > Battlegrounds", "Player vs. Player > World", "Kills > Honorable Kills", "Kills > Killing Blows", "Deaths > Battlegrounds" } },
    { "Professions", { "Skills", "Skills > Professions", "Skills > Secondary Skills" } },
    { "Wealth", { "Character > Wealth", "Character > Gear" } },
    { "Consumed & Collected", { "Character > Consumables" } },
}
-- -> { groups = { { title, gains, rows = { { id, label, value, tip, gain, you } } } }, dungeons = { { name, raid, n, gain, note } },
--      cleared, legend }. opts.mine: your own sheet beside theirs (compare: no gains, no legend). opts.list: the history the gains
--      come from (default: that GUID's). opts.now: for the legend's age. Rows only where the sheet (or yours, comparing) has a value.
function S.Sheet(sheet, opts)
    opts = opts or {}
    local D, mine = ns.StatsData, opts.mine
    local d, base = {}, nil
    if not mine then d, base = S.Delta(opts.list or S.History(sheet.guid), sheet) end
    local function gain(id) return d[id] and S.Gain(d[id], kindOf(id)) or nil end
    local where = {}
    for gi, g in ipairs(S.GROUPS) do for _, cat in ipairs(g[2]) do where[cat] = gi end end
    local out = { groups = {}, dungeons = {} }
    for gi, g in ipairs(S.GROUPS) do out.groups[gi] = { title = g[1], gains = 0, rows = {} } end
    for _, r in ipairs(D.ids) do
        local gi, id = where[r[5]], r[1]
        local has = sheet.e[id] or (mine and mine.e and mine.e[id] and not r[3])
        if gi and has then
            local g = out.groups[gi]
            local value, tip = show(sheet, id)
            local x = { id = id, label = r[4], value = value, tip = tip, gain = gain(id) }
            if mine then x.you = r[3] and "-" or show(mine, id) end
            if x.gain then g.gains = g.gains + 1 end
            g.rows[#g.rows + 1] = x
        end
    end
    local yes, cleared = 0, 0
    for _, r in ipairs(D.inst) do
        local x = { name = r[1], raid = r[2] }
        if r[3] == "yes" then
            local best
            for _, id in ipairs(r[4]) do local e = sheet.e[id]; if e and type(e.n) == "number" and (not x.n or e.n > x.n) then x.n, best = e.n, id end end
            x.gain = best and gain(best) or nil
            if mine then local y; for _, id in ipairs(r[4]) do local e = mine.e and mine.e[id]; if e and type(e.n) == "number" and (not y or e.n > y) then y = e.n end end; x.you = y and group(y) or "-" end
            if not r[2] then yes = yes + 1; if (x.n or 0) > 0 then cleared = cleared + 1 end end
            if not x.n then x.note, x.tip = "no kills yet", "No final-boss kill counted yet" end
        elseif r[3] == "probe" then x.note, x.tip = "probe", "Not tracked: the game's counter may not move (probe)"
        else x.note, x.tip = "not tracked", "The game's statistics don't track this one" end
        out.dungeons[#out.dungeons + 1] = x
    end
    out.cleared = string.format("%.0f of %.0f tracked dungeons cleared", cleared, yes)
    if base and next(d) then out.legend = "+ since " .. S.Since(math.max(0, (tonumber(opts.now) or tonumber((call(_G.GetServerTime))) or 0) - (base.at or 0))) end
    return out
end

function S.CompareOn() return type(_G.TorporSimDB) == "table" and _G.TorporSimDB.statsCompare == true end
function S.SetCompare(on) if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; _G.TorporSimDB.statsCompare = on and true or nil end

---------------------------------------------------------------- John tools (F300): the tracked state, saving the sheet, the probe; never a statistic's value
function S.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["stats.tracked"] then return end
    TL.Register("stats.tracked", { kind = "read", desc = "Whether the game's statistics count a dungeon's or raid's final-boss kills (yes, probe, no) and how many runs our logs hold",
        args = { name = { type = "string", req = true, max = 60 } }, returns = "{ tracked = yes|probe|no|unknown, runs }",
        run = function(a)
            local d = S.Dungeon(a.name)
            return { tracked = d and d.tracked or "unknown", runs = ns.History and ns.History.Count and ns.History.Count(a.name) or nil }
        end })
    TL.Register("stats.capture", { kind = "action", desc = "Save the player's statistics sheet now (skipped in combat, in an instance or half loaded)",
        returns = "{ saved, why }", run = function() local ok, why = S.CaptureOwn(); return { saved = ok and true or false, why = not ok and why or nil } end })
    TL.Register("stats.probe", { kind = "action", desc = "Run the statistics API probe (/tsim dump stats); /reload saves it",
        returns = "true | false", run = function() return ns.Dump and ns.Dump.Start({ "stats" }) and true or false end })
    -- F352: the inspected sheet stays on this computer, so John gets the request's state only, never their values
    TL.Register("stats.inspect", { kind = "action", desc = "Ask the game for your target's lifetime statistics (shown in the Inspect pane; one request at a time, 5 s apart, never in combat)",
        returns = "{ ok, state = sent|queued|inflight|own, secs, why }", run = function()
            local ok, state, secs = S.Request("target", "tool")
            return { ok = ok and true or false, state = ok and state or nil, secs = secs, why = not ok and (S.MSG[state] or state) or nil }
        end })
    TL.Register("stats.inspect_state", { kind = "read", desc = "State of the statistics request: pending or queued, and why the last one ended",
        returns = "{ pending, queued_secs, last }", run = function()
            local p, l = S.Pending(), S.LastCompare()
            local t = tonumber((call(_G.GetTime))) or 0
            return { pending = p ~= nil, queued_secs = p and not p.sent and math.max(0, p.at - t) or nil, last = l and (l.why and (S.MSG[l.why] or l.why) or "loaded") or nil }
        end })
    TL.Register("stats.compare", { kind = "action", desc = "Turn 'compare with me' on or off in the Inspect statistics pane", args = { on = { type = "boolean", req = true } },
        returns = "{ on }", run = function(a) S.SetCompare(a.on); if ns.Raid and ns.Raid.StatsPaneRefresh then pcall(ns.Raid.StatsPaneRefresh) end; return { on = S.CompareOn() } end })
end

function S.OnEvent(e, arg)
    if e == "PLAYER_LOGIN" then
        pcall(S.RegisterTools)
        S.Load()
        S.InstallCompare()
        guard()
        local T = _G.C_Timer
        if type(T) == "table" and type(T.After) == "function" then T.After(5, function() pcall(S.CaptureOwn) end) end
    elseif e == "PLAYER_LOGOUT" then
        pcall(S.CaptureOwn)
    elseif e == "INSPECT_ACHIEVEMENT_READY" then
        S.OnComparisonReady(arg)
    elseif e == "PLAYER_TARGET_CHANGED" then
        if cmp.pending and cmp.pending.unit == "target" then finish(cmp.pending, "target") end
    elseif e == "PLAYER_REGEN_DISABLED" then
        if cmp.pending then finish(cmp.pending, "combat") end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if cmp.guardLater then cmp.guardLater = nil; guard() end
    elseif e == "ADDON_LOADED" and arg == "Blizzard_AchievementUI" then
        guard()
    end
end
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and type(f) == "table" then
        for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_LOGOUT", "INSPECT_ACHIEVEMENT_READY", "PLAYER_TARGET_CHANGED", "PLAYER_REGEN_DISABLED",
            "PLAYER_REGEN_ENABLED", "ADDON_LOADED" }) do pcall(f.RegisterEvent, f, ev) end
        pcall(f.SetScript, f, "OnEvent", (ns.Guard or function(_, fn) return fn end)("Stats.OnEvent", function(_, e, arg) S.OnEvent(e, arg) end))
    end
end

return S
