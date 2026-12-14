-- TorporSim: the guild-only data features. TorporSim itself ships NO pack data; the separate addon TorporSim_Guild (LoadOnDemand, built by
-- tools/build-guild-addon.mjs, downloaded from the members-only aggro.torpor.dk) fills the global TorporSimGuildData. This file holds the logic
-- (no frames): data loading/absent, page models, challenge/achievement progress, calendar maths, tooltip lines, zone lore toast, quest log lines.
-- GuildTabs.lua draws the pages. Without TorporSim_Guild every page shows GD.INSTALL and nothing else. Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local GD = {}
ns.GD = GD

GD.ADDON = "TorporSim_Guild"
GD.INSTALL = "Install TorporSim_Guild from aggro.torpor.dk (guild members)"
GD.state = { exp = {}, talentSpec = nil, period = "week", sec = {}, jf = {} } -- jf: dungeon page filters { q, usable, slot, fav }
local DAY, WEEK, WEEK0 = 86400, 604800, 1577862000 -- 2020-01-01 07:00 UTC, a Wednesday: the site's week number origin
local floor, min, max = math.floor, math.min, math.max

local function now() return (_G.time or os.time)() end
local function lc(s) return tostring(s or ""):lower() end
local function opt(k) local S = ns.Settings; if S and S.Get then return S.Get(k) end; return true end
local function inCombat() local f = _G.InCombatLockdown; if type(f) ~= "function" then return false end; local ok, c = pcall(f); return ok and c and true or false end
local function call(name, ...) local f = _G[name]; if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function fit(s, n) local T = ns.Theme; if T and T.Fit then return T.Fit(s, n) end; s = tostring(s or ""); return #s > n and s:sub(1, n - 3) .. "..." or s end
local function chardb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.guild) ~= "table" then d.guild = {} end
    return d.guild
end

---------------------------------------------------------------- data: installed? loaded?
function GD.Installed()
    local C = _G.C_AddOns
    if type(C) == "table" and type(C.DoesAddOnExist) == "function" then
        local ok, e = pcall(C.DoesAddOnExist, GD.ADDON)
        if ok then return e and true or false end
    end
    local f = (type(C) == "table" and C.GetAddOnInfo) or _G.GetAddOnInfo
    if type(f) ~= "function" then return false end
    local ok, a, _, _, _, reason = pcall(f, GD.ADDON)
    if not ok or a == nil then return false end
    if type(a) == "table" then return a.name ~= nil end -- newer clients return one table
    return reason ~= "MISSING"
end

local function loaded()
    local g = _G.TorporSimGuildData
    if type(g) == "table" and type(g.meta) == "table" then return g end
end
-- the data table, loading TorporSim_Guild on first use (never in combat); nil when it is not installed
function GD.Data()
    local g = loaded()
    if g then return g end
    if GD.loadFailed or inCombat() or not GD.Installed() then return nil end
    local C = _G.C_AddOns
    local load = (type(C) == "table" and C.LoadAddOn) or _G.LoadAddOn
    if type(load) ~= "function" then return nil end
    pcall(load, GD.ADDON)
    g = loaded()
    if not g then GD.loadFailed = true end
    return g
end
function GD.Meta() local d = GD.Data(); return d and d.meta end
-- 4.21 P1.3: the floors table for the map consumers — the guild's (TorporSim_Guild Floors.lua, full floors + boss pins + routes) when
-- installed, otherwise the public fallback ns.Floors (TorporSim_Data carries a compact floor/boss coordinate table), so floor maps and
-- boss pins render on public installs too. nil when neither is there. ns.Floors goes through TorporSim/Data.lua's lazy accessor.
function GD.Floors()
    local d = GD.Data()
    local f = d and type(d.floors) == "table" and d.floors
    if f then return f end
    local g = ns.Floors
    return type(g) == "table" and g or nil
end

---------------------------------------------------------------- F371 aura groups (Auras.lua: wago.tools DB2, secondary to the client's aura tokens)
-- G.auras = { cats = {"stun", ...}, f = {[spellID] = bits, bit i-1 = cats[i]}, n = {[spellID] = name} }. Without the pack every answer is "unknown",
-- so the aura engine works on client tokens alone. A secret spell ID is never used as a table key.
local auraIdx, auraLists, auraOf = {}, {}, nil
local function auras(id)
    local d = GD.Data()
    local a = d and type(d.auras) == "table" and type(d.auras.f) == "table" and d.auras or nil
    if a ~= auraOf then
        auraOf, auraIdx, auraLists = a, {}, {}
        for i, c in ipairs(a and a.cats or {}) do auraIdx[c] = 2 ^ (i - 1) end
    end
    if not a or (id ~= nil and ((_G.issecretvalue and _G.issecretvalue(id)) or type(id) ~= "number")) then return nil end
    return a
end
function GD.AuraHas(id, cat)
    local a, b = auras(id), auraIdx[cat]
    local v = a and b and a.f[id]
    return v ~= nil and v ~= false and floor(v / b) % 2 == 1
end
function GD.AuraName(id) local a = auras(id); return a and a.n and a.n[id] or nil end
function GD.AuraList(cat) -- sorted spell IDs of one category (cached; e.g. a container include filter or the Settings search)
    local a = auras(nil)
    if a and auraLists[cat] then return auraLists[cat] end
    local l, b = {}, auraIdx[cat]
    if a and b then for id, v in pairs(a.f) do if floor(v / b) % 2 == 1 then l[#l + 1] = id end end end
    table.sort(l)
    if a then auraLists[cat] = l end
    return l
end

---------------------------------------------------------------- time maths (EU reset, Danish month, raid nights)
local function dfc(y, m, d) -- days since 1970-01-01 of a civil date
    if m <= 2 then y = y - 1 end
    local era = floor(y / 400)
    local yoe = y - era * 400
    local doy = floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
    return era * 146097 + yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy - 719468
end
-- next EU raid reset (Wednesday 07:00 UTC) strictly after t
function GD.NextReset(t)
    t = t or now()
    local x = t - 7 * 3600
    local d = floor(x / DAY)
    local c = (d + ((3 - (d + 4) % 7) % 7)) * DAY + 7 * 3600
    if c <= t then c = c + WEEK end
    return c
end
-- the site's challenge week number (resets Wednesday 07:00 UTC)
function GD.WeekNo(t) return floor((GD.NextReset(t or now()) - WEEK - WEEK0) / WEEK + 0.5) end
local function lastSunday(y, m)
    local d = dfc(y, m, 31)
    return (d - (d + 4) % 7) * DAY + 3600 -- 01:00 UTC on the last Sunday of the 31-day month m
end
function GD.CphOffset(t) -- seconds Copenhagen is ahead of UTC (CET/CEST)
    local y = tonumber((_G.date or os.date)("!%Y", t))
    return (t >= lastSunday(y, 3) and t < lastSunday(y, 10)) and 7200 or 3600
end
-- the site's monthly period: calendar month in Europe/Copenhagen; no = year*12+month0
function GD.MonthNo(t)
    t = t or now()
    local p = (_G.date or os.date)("!*t", t + GD.CphOffset(t))
    return p.year * 12 + p.month - 1
end
function GD.MonthEnd(t)
    local no = GD.MonthNo(t or now()) + 1
    local u = dfc(floor(no / 12), no % 12 + 1, 1) * DAY
    return u - GD.CphOffset(u - 7200)
end
function GD.Dur(s)
    s = max(0, floor(s))
    local d, h, m = floor(s / DAY), floor(s % DAY / 3600), floor(s % 3600 / 60)
    if d > 0 then return string.format("%dd %dh", d, h) end
    if h > 0 then return string.format("%dh %dm", h, m) end
    return string.format("%dm", max(1, m))
end
local DOW = { Sun = 1, Mon = 2, Tue = 3, Wed = 4, Thu = 5, Fri = 6, Sat = 7 }
-- the next n dates (local clock) on the guild's raid nights (meta.nights, e.g. {"Sun","Mon"}): { {t = midday of the day, label} }
function GD.NextNights(nights, t, n)
    local want, out = {}, {}
    for _, k in ipairs(type(nights) == "table" and nights or {}) do want[DOW[k] or 0] = true end
    t = t or now()
    for i = 0, 20 do
        local p = (_G.date or os.date)("*t", t + i * DAY)
        if want[p.wday] then out[#out + 1] = { t = t + i * DAY, label = (_G.date or os.date)("%a %d %b", t + i * DAY) } end
        if #out >= (n or 3) then break end
    end
    return out
end

---------------------------------------------------------------- counters: the site's rules (challenges.js counters/haveOf) over killTotals
function GD.Ents() -- lifetime boss kills [{zone, name, n}] from Log.lua
    local L = ns.Log
    if not (L and L.KillTotals) then return {} end
    local ok, t = pcall(L.KillTotals)
    return ok and type(t) == "table" and t or {}
end
local function bump(t, k, n) t[k] = (t[k] or 0) + n end
function GD.Counters(ents, level, ri)
    ri = ri or {}
    local byInst, byBoss = {}, {}
    for name, i in pairs(ri) do
        byInst[lc(name)] = name
        for _, b in ipairs(i.b or {}) do if not byBoss[lc(b)] then byBoss[lc(b)] = name end end
    end
    local c = { level = tonumber(level) or 0, bosses = 0, dungeonBosses = 0, raidBosses = 0, raidZones = {}, instBosses = {}, bossKills = {}, kills = {} }
    local per = {}
    for _, k in ipairs(ents or {}) do
        local inst = byInst[lc(k.zone)] or byBoss[lc(k.name)]
        local n = k.n or 1
        if inst then
            c.bosses = c.bosses + n; bump(c.instBosses, inst, n); bump(c.bossKills, lc(k.name), n)
            if ri[inst].raid then c.raidBosses = c.raidBosses + n; bump(c.raidZones, inst, n) else c.dungeonBosses = c.dungeonBosses + n end
            if #(ri[inst].b or {}) > 0 then per[inst] = per[inst] or {}; bump(per[inst], lc(k.name), n) end
        end
    end
    for inst, m in pairs(per) do
        local lo
        for _, b in ipairs(ri[inst].b) do local v = m[lc(b)] or 0; if not lo or v < lo then lo = v end end
        c.kills[inst] = lo or 0 -- full clears: the least-killed boss
    end
    return c
end
local function dlt(a, b) return max(0, (tonumber(a) or 0) - (tonumber(b) or 0)) end
local function sub(cur, base, f, key) return max(0, ((cur[f] or {})[key] or 0) - ((base[f] or {})[key] or 0)) end
local function sumKills(cur, base, ri, raid)
    local s = 0
    for inst, v in pairs(cur.kills) do if (ri[inst] and ri[inst].raid and true or false) == raid then s = s + dlt(v, base.kills[inst]) end end
    return s
end
-- progress made since `base` for one rule, and what is needed; nil when the addon cannot count that rule (the site shows it)
function GD.Have(rule, cur, base, ri)
    if type(rule) ~= "table" or not cur or not base then return nil end
    ri = ri or {}
    local t, need = rule.type, tonumber(rule.n) or 1
    if t == "level" then return dlt(cur.level, base.level), need
    elseif t == "bosses" then return dlt(cur.bosses, base.bosses), need
    elseif t == "dungeonBosses" then return dlt(cur.dungeonBosses, base.dungeonBosses), need
    elseif t == "raidBosses" then return (rule.zone and sub(cur, base, "raidZones", rule.zone) or dlt(cur.raidBosses, base.raidBosses)), need
    elseif t == "instance" then return sub(cur, base, "kills", rule.name), need
    elseif t == "boss" then return sub(cur, base, "bossKills", lc(rule.name)), need
    elseif t == "bossSet" then
        if type(rule.names) ~= "table" or #rule.names == 0 then return nil end
        local lo
        for _, n in ipairs(rule.names) do local v = sub(cur, base, "bossKills", lc(n)); if not lo or v < lo then lo = v end end
        return lo, need
    elseif t == "instancesHit" then
        local h = 0
        for _, n in ipairs(rule.names or {}) do if sub(cur, base, "instBosses", n) > 0 then h = h + 1 end end
        return h, need
    elseif t == "dungeons" then return sumKills(cur, base, ri, false), need
    elseif t == "raidClears" then return sumKills(cur, base, ri, true), need
    end
    return nil
end
-- lifetime progress for a guild achievement rule: have, need (nil = tracked on the site only)
function GD.AchHave(rule, cur)
    if type(rule) ~= "table" or not cur then return nil end
    local t = rule.type
    if t == "level" then return cur.level, tonumber(rule.n) or 1
    elseif t == "kills" or t == "bossKills" then return cur.bossKills[lc(rule.boss)] or 0, tonumber(rule.n) or 1
    elseif t == "instanceClear" then return cur.kills[rule.instance] or 0, 1
    elseif t == "instanceClears" then return cur.kills[rule.instance] or 0, tonumber(rule.n) or 1
    end
end

-- baseline of the kill counters at the start of the current week/month (first seen = first login in the period, as on the site)
function GD.EnsureBase(t)
    if not GD.Installed() and not loaded() then return end
    t = t or now()
    local g = chardb()
    if type(g.base) ~= "table" then g.base = {} end
    local lvl = tonumber(call("UnitLevel", "player")) or 0
    for kind, no in pairs({ week = GD.WeekNo(t), month = GD.MonthNo(t) }) do
        local b = g.base[kind]
        if type(b) ~= "table" or b.no ~= no then
            local e = {}
            for i, k in ipairs(GD.Ents()) do e[i] = { zone = k.zone, name = k.name, n = k.n } end
            g.base[kind] = { no = no, lvl = lvl, e = e }
        end
    end
end

---------------------------------------------------------------- tooltip / quest / lore lines
local function pct(p)
    p = tonumber(p) or 0
    if p >= 10 then return string.format("%d%%", floor(p + 0.5)) end
    return (string.format("%.1f", p):gsub("%.0$", "")) .. "%"
end
-- "Drop: 12% from Rattlecage Skeleton (n=40), 5% from Boss": observed loot windows (Everloot), best two sources
function GD.DropLine(id)
    local d = GD.Data()
    local t = d and type(d.drops) == "table" and d.drops[tonumber(id)]
    if type(t) ~= "table" or not t[1] then return nil end
    local s = string.format("Drop: %s from %s (n=%d)", pct(t[1].p), t[1].s, t[1].w or 0)
    if t[2] then s = s .. string.format(", %s from %s", pct(t[2].p), t[2].s) end
    return s
end
-- quest log tooltip lines: chain + step, where it starts, the next step
function GD.QuestLines(qid)
    local d = GD.Data()
    qid = tonumber(qid)
    if not d or not qid then return nil end
    local out, qc = {}, type(d.qchain) == "table" and d.qchain[qid]
    local ch = qc and type(d.chains) == "table" and d.chains[qc[1]]
    if ch and ch.s then
        out[#out + 1] = string.format("Chain: %s, step %d/%d", ch.n, qc[2], #ch.s)
        if qc[2] > 1 and ch.s[1] then out[#out + 1] = "Starts: " .. ch.s[1].n .. (ch.s[1].z and (" (" .. ch.s[1].z .. ")") or "") end
        local nx = ch.s[qc[2] + 1]
        out[#out + 1] = nx and ("Next: " .. nx.n .. " - " .. fit(nx.t, 90)) or ("Last step" .. (ch.item and (": " .. ch.item) or ""))
    end
    local st = type(d.qstart) == "table" and d.qstart[qid]
    if st then out[#out + 1] = string.format("Dungeon quest: %s, starts with %s", st[1], fit(st[2], 70)) end
    local g = type(d.qgist) == "table" and d.qgist[qid]
    if #out > 0 and g then out[#out + 1] = fit(g, 120) end
    return #out > 0 and out or nil
end
function GD.Lore(zone)
    local d = GD.Data()
    local l = d and type(d.lore) == "table" and d.lore.zones
    return type(l) == "table" and l[tostring(zone or "")] or nil
end

---------------------------------------------------------------- page models: { head = string, rows = {...}, btns = { {label, fn} } } or { msg = GD.INSTALL }
local function absent() return { msg = GD.INSTALL, rows = {} } end
local function lo(range) return tonumber(tostring(range or ""):match("^(%d+)")) or 0 end
local function hi(range) return tonumber(tostring(range or ""):match("(%d+)%s*$")) or 0 end
local function playerLevel() return tonumber(call("UnitLevel", "player")) or 1 end

-- instances only the Horde can enter (inside Orgrimmar; Ruins of Lordaeron is open to the Alliance): never listed for an Alliance player (the builder drops them from the data too)
GD.HORDE_ONLY = { ["Ragefire Chasm"] = true }
function GD.Instances(d, faction)
    local list = {}
    for _, i in ipairs(d.inst or {}) do
        if not (faction == "Alliance" and GD.HORDE_ONLY[i.n]) then list[#list + 1] = i end
    end
    return list
end
local function faction() local f = call("UnitFactionGroup", "player"); return f == "Horde" and "Horde" or "Alliance" end
GD.Faction = faction
-- Dungeons page: instance list; the opened one gets "Before you go", bosses (killed this lockout = done) with filtered loot, and its quests.
-- Search (name across all instances, 50 results max) and the favourites view replace the list. Filters live in GD.state.jf.
function GD.DungeonModel(d, level, exp, fac, class, t)
    local J = ns.Journal
    GD.state.jf = GD.state.jf or {}
    local jf = GD.state.jf
    local list = GD.Instances(d, fac or faction())
    local function mine(i) return level >= lo(i.lv) - 2 and level <= max(hi(i.lv), lo(i.lv)) + 2 end
    table.sort(list, function(a, b) -- dungeons by level, then raids (the rows are grouped under level-band headings below)
        if (a.r and true or false) ~= (b.r and true or false) then return not a.r end
        if lo(a.lv) ~= lo(b.lv) then return lo(a.lv) < lo(b.lv) end
        return a.n < b.n
    end)
    local rows = {}
    local head = "Dungeons & raids - click one to open it"
    local function lootRow(l, ind, sub)
        local up = J and J.Upgrade(l.id)
        return { k = "loot", ind = ind, itemId = l.id, name = l.n, star = (J and J.IsFav(l.id)) or nil, up = up,
            sub = (sub or l.s or "") .. (up and ("  " .. J.UpText(up)) or ""), val = l.p and pct(l.p) or "",
            tip = l.p and { l.n, string.format("Drops %s of loot windows (%d seen)", pct(l.p), l.w or 0) } or nil }
    end
    local f = { q = lc(jf.q), usable = jf.usable, slot = jf.slot, class = class, stats = jf.stats, resists = jf.resists, bands = jf.bands, level = level }
    local finder = (jf.stats and #jf.stats > 0) or (jf.resists and #jf.resists > 0) or (jf.bands and #jf.bands > 0)
    if J and (jf.fav or f.q ~= "" or finder) then -- search / favourites across every instance
        local ids
        if jf.fav then ids = {}; for _, id in ipairs(J.FavIds()) do ids[id] = true end end
        local found, more = nil, 0
        if finder and J.FindLoot then f.ids = ids; found, more = J.FindLoot(list, f) else found = J.Scan(list, f, ids) end
        for _, r in ipairs(found) do rows[#rows + 1] = lootRow({ id = r.id, n = r.name, s = r.slot, p = r.p }, 0, r.inst .. " - " .. r.boss) end
        if jf.fav and not (f.usable or f.slot or f.q ~= "" or finder) then
            local have = {}
            for _, r in ipairs(found) do have[r.id] = true end
            for _, id in ipairs(J.FavIds()) do
                if not have[id] then rows[#rows + 1] = { k = "loot", itemId = id, name = "item " .. id, star = true, sub = (J.Sources and (J.Sources(id, list, 1)[1] or {}).text) or "not in the dungeon data", val = "" } end
            end
        end
        local what = jf.fav and "Favourites" or (f.q ~= "" and ("Search: " .. jf.q)) or ("Filter: " .. J.FilterLabel(jf))
        head = what .. string.format(" - %d item(s)%s", #rows, more > 0 and string.format(" (%.0f more)", more) or (#found >= 50 and " (first 50)" or ""))
        return { head = head, rows = rows, count = #list, tools = true }
    end
    local at = t or now()
    -- level-band headings ("Levels 10-19 - 5 dungeons", "Raids - 3"), the way the player thinks about where to go next
    local function band(i) if i.r then return "raid" end; return math.min(60, math.floor(lo(i.lv) / 10) * 10) end
    local nIn = {}
    for _, i in ipairs(list) do local b = band(i); nIn[b] = (nIn[b] or 0) + 1 end
    local cur
    for _, i in ipairs(list) do
        local b = band(i)
        if b ~= cur then
            cur = b
            local n = nIn[b]
            rows[#rows + 1] = { k = "sec", bandHead = true, name = b == "raid" and string.format("Raids - %d", n)
                or string.format("%s - %d %s", b >= 60 and "Level 60" or string.format("Levels %d-%d", b, b + 9), n, n == 1 and "dungeon" or "dungeons") }
        end
        local open = exp[i.n]
        local qn, qd = #(i.q or {}), 0
        if J and qn > 0 then for _, q in ipairs(i.q) do if J.QuestStatus(q.id) == "done" then qd = qd + 1 end end end
        local where = (i.loc or "") .. (qn > 0 and string.format("%s%d/%d quests", (i.loc and i.loc ~= "") and "  -  " or "", qd, qn) or "")
        rows[#rows + 1] = { k = "inst", key = i.n, name = (open and "- " or "+ ") .. i.n, sub = where, val = i.lv ~= "" and ("lvl " .. i.lv) or "", hot = mine(i),
            tip = { i.n, i.d } }
        if open then
            if J then for _, r in ipairs(J.Prep(i, level)) do rows[#rows + 1] = r end end
            local from = J and J.Since(i, at)
            for _, b in ipairs(i.b or {}) do
                local items = {}
                for _, l in ipairs(b.l or {}) do
                    if not J or J.Match(l, f) then items[#items + 1] = l end
                end
                rows[#rows + 1] = { k = "boss", ind = 1, name = b.n, sub = b.lv and ("lvl " .. b.lv) or "", val = #items .. " items", done = (J and J.Killed(i.n, b.n, from)) or nil,
                    tip = { b.n, d.lore and d.lore.bosses and d.lore.bosses[b.n] } }
                for _, l in ipairs(items) do rows[#rows + 1] = lootRow(l, 2) end
            end
            if J then for _, r in ipairs(J.QuestRows(i)) do rows[#rows + 1] = r end end
        end
    end
    -- trophies and run history (RunCard.lua): a short tail under the list, or on top after /tsim trophies | /tsim runs
    local RC = ns.RunCard
    if RC and RC.Sections then
        local focus, extra = GD.state.sec, {}
        for _, sct in ipairs(RC.Sections()) do
            local want = focus == (sct.key)
            if want or (not focus and #sct.rows > 0) then
                extra[#extra + 1] = { k = "sec", name = sct.title }
                if sct.shelf and #sct.shelf > 0 and _G.CreateFrame and RC.ShelfRows then -- trophies as icons on shelves (the text list when there are no frames)
                    for n, r in ipairs(RC.ShelfRows(#sct.shelf)) do
                        if want or n == 1 then
                            local items = {}
                            local got = 0
                            for i = r[1], r[2] do items[#items + 1] = sct.shelf[i]; if not sct.shelf[i].empty then got = got + 1 end end
                            extra[#extra + 1] = { k = "shelf", items = items, name = got .. " trophies", sub = "", val = "" }
                        end
                    end
                else
                    for i, txt in ipairs(sct.rows) do if want or i <= 3 then extra[#extra + 1] = { name = txt, sub = "", val = "" } end end
                end
                if #sct.rows == 0 then extra[#extra + 1] = { name = sct.empty or "-", sub = "", val = "" } end
            end
        end
        if focus then
            table.insert(extra, 1, { k = "sec", name = "Back to the dungeon list", fn = function() GD.state.sec = nil end })
            for i = #extra, 1, -1 do table.insert(rows, 1, extra[i]) end
        else
            for _, r in ipairs(extra) do rows[#rows + 1] = r end
        end
    end
    return { head = head, rows = rows, count = #list, tools = true }
end

local function myTree(d, class)
    local best = d.talents and d.talents.best and d.talents.best[class]
    return best and best[1] and best[1].n
end
-- the player's own spec: the imported plan's ("shaman-enhancement" -> "Enhancement"), else the tree with most points, else nil
local function mySpec(class)
    local p = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.plan
    local sp = p and type(p.meta) == "table" and type(p.meta.spec) == "string" and p.meta.spec
    if sp and sp ~= "" and sp ~= "?" then
        local c, rest = sp:match("^(%a+)%-(.+)$")
        if not c or c:upper() == class then return lc(rest or sp) end
    end
    local LV = ns.Level
    if LV and LV.SpecName then local ok, n = pcall(LV.Real, LV.SpecName); if ok and type(n) == "string" and n ~= "?" then return lc(n) end end
end
-- a Talents Forever code "shaman/60/<tree1>-<tree2>-<tree3>-<extra>" -> the talent string "<tree1>-<tree2>-<tree3>", or nil
function GD.CodeTalents(code)
    local a, b, c = tostring(code or ""):match("^%a+/%d+/([0-5]*)%-([0-5]*)%-([0-5]*)")
    return a and (a .. "-" .. b .. "-" .. c) or nil
end
-- the levelling order { name, n, name, n, ... } from level `from`: steps { name, n, lo, hi } and talent name -> "lvl 10-14, 30"
function GD.OrderLevels(o, from)
    local steps, levels, lvl = {}, {}, tonumber(from) or 10
    for i = 1, #(o or {}), 2 do
        local name, n = o[i], tonumber(o[i + 1]) or 1
        local r = n > 1 and string.format("%d-%d", lvl, lvl + n - 1) or tostring(lvl)
        steps[#steps + 1] = { name = name, n = n, range = r }
        levels[name] = levels[name] and (levels[name] .. ", " .. r) or ("lvl " .. r)
        lvl = lvl + n
    end
    return steps, levels
end
-- the build to draw: the row whose key is `want`, else the row marked `mine` (sim best of your spec), else the first row with a string
function GD.PickBuild(rows, want)
    local mine, first
    for _, r in ipairs(rows) do
        if r.str then
            if want and r.key == want then return r end
            if r.mine and not mine then mine = r end
            first = first or r
        end
    end
    return mine or first
end
local function popRow(b, key) -- the build summary repeats the points and the tree names the row already shows: keep the counts
    local sub = tostring(b.sum or ""):gsub("^[%d/]+%s*%b()[,%s]*", ""):gsub(",?%s*as of .*$", "")
    local _, levels = GD.OrderLevels(b.o, b.f)
    return { k = "talent", name = b.n, sub = sub, val = table.concat(b.pts or {}, "/"), tip = { b.n, b.sum, "Code: " .. tostring(b.code), "Click: draw this build" },
        key = key, str = GD.CodeTalents(b.code), levels = levels }
end
function GD.TalentModel(d, class)
    local T = d.talents or {}
    local best, pop = T.best and T.best[class], T.pop and T.pop[class]
    if not best then return { head = "No talent data for your class", rows = {} } end
    local mine = mySpec(class)
    local rows = { { k = "sec", name = "Sim best (wowsim)" } }
    local order = {}
    for _, e in ipairs(best) do if mine and lc(e.n) == mine then table.insert(order, 1, e) else order[#order + 1] = e end end
    for i, e in ipairs(order) do
        rows[#rows + 1] = { k = "talent", name = e.n, sub = e.str, val = table.concat(e.pts or {}, "/"), tip = { e.n .. " " .. table.concat(e.pts or {}, "/"), "Talent string: " .. tostring(e.str), "Best simmed build for this tree", "Click: draw this build" },
            key = "best:" .. tostring(e.id or "") .. ":" .. tostring(e.n), str = e.str, mine = i == 1 and mine and lc(e.n) == mine or nil }
    end
    local specs = {}
    for name in pairs(pop or {}) do specs[#specs + 1] = name end
    table.sort(specs)
    local sel = GD.state.talentSpec
    if not (sel and pop and pop[sel]) then
        sel = nil
        for _, n in ipairs(specs) do if mine and lc(n) == mine then sel = n end end -- your own spec first
        if not sel then sel = myTree(d, class); if not (sel and pop and pop[sel]) then sel = specs[1] end end
    end
    GD.state.talentSpec = sel
    rows[#rows + 1] = { k = "sec", name = "Popular build (Talents Forever): " .. tostring(sel), tip = { "Popular builds from Talents Forever", "Your own spec is shown first" } }
    for i, b in ipairs(sel and pop[sel] or {}) do
        local key = "pop:" .. tostring(sel) .. ":" .. i
        rows[#rows + 1] = popRow(b, key)
        for _, st in ipairs((GD.OrderLevels(b.o, b.f))) do
            rows[#rows + 1] = { k = "step", ind = 1, name = st.name .. (st.n > 1 and (" x" .. st.n) or ""), val = "lvl " .. st.range, talent = st.name, of = key }
        end
    end
    local others = {}
    for _, n in ipairs(specs) do if n ~= sel then others[#others + 1] = n end end
    if #others > 0 then rows[#rows + 1] = { k = "sec", name = "Other specs" } end
    for _, n in ipairs(others) do
        rows[#rows + 1] = { k = "sec", ind = 1, name = n }
        for i, b in ipairs(pop[n]) do local r = popRow(b, "pop:" .. n .. ":" .. i); r.ind = 1; rows[#rows + 1] = r end
    end
    local function cycle() local ix = 1; for i, s in ipairs(specs) do if s == sel then ix = i end end; GD.state.talentSpec = specs[ix % #specs + 1] end
    -- the drawn build: clicking a build row selects it (GuildTabs refreshes after fn)
    local build = GD.PickBuild(rows, GD.state.talentSel)
    for _, r in ipairs(rows) do
        if r.str then local key = r.key; r.fn = function() GD.state.talentSel = key end end
        r.selected = build and r.key == build.key or nil
    end
    local head = "Your class: " .. class:sub(1, 1) .. class:sub(2):lower() .. (build and ("   Showing: " .. build.name) or "")
    return { head = head, rows = rows, build = build, btns = #specs > 1 and { { "Next spec", cycle } } or nil }
end

local function sectionFits(id, race, class)
    race, class = lc(race), lc(class)
    for tag in id:gmatch("not%-(%a+)") do if tag == race or tag == class then return false end end
    local pos = {}
    for _, tag in ipairs({ "nightelf", "hunter", "dwarf", "gnome", "human" }) do
        local s = id:find(tag, 1, true)
        if s and id:sub(max(1, s - 4), s - 1) ~= "not-" then pos[#pos + 1] = tag end
    end
    if #pos == 0 then return true end
    for _, tag in ipairs(pos) do if tag == race or tag == class then return true end end
    return false
end
GD.SectionFits = sectionFits
local PAGE = 10
local MAX_QUESTS = 10
-- above the levels our route covers: the Where-next questing zones for the level and up to 10 quests you can take there now (d.zq = per zone
-- { {level, min level, name, giver, objective}, ... } from the builder's quest pack)
function GD.BeyondRoute(d, level)
    local lo_, hi_
    for _, s in ipairs(d.route or {}) do lo_ = min(lo_ or s.lo, s.lo); hi_ = max(hi_ or s.hi, s.hi) end
    local head = lo_ and string.format("Our route covers %d-%d; for your level:", lo_, hi_) or "No levelling route in the data; for your level:"
    local W = ns.Where
    local q = W and W.WhereToQuest and ns.Zones and W.WhereToQuest(ns.Zones, level, { faction = faction() }) or { zones = {} }
    local rows = {}
    if q.endgame then return { head = head, rows = { { k = "sec", name = "Level 60: dungeons, raids and reputation from here" } } } end
    if #q.zones == 0 then return { head = head, rows = { { k = "sec", name = "No zone data for your level" } } } end
    local pool = {}
    for zi, z in ipairs(q.zones) do
        for _, e in ipairs(type(d.zq) == "table" and d.zq[z.name] or {}) do
            if (tonumber(e[2]) or 0) <= level and (tonumber(e[1]) or 0) >= level - 4 and (tonumber(e[1]) or 0) <= level + 2 then
                pool[#pool + 1] = { zi = zi, e = e, gap = math.abs(e[1] - level) }
            end
        end
    end
    table.sort(pool, function(a, b) if a.gap ~= b.gap then return a.gap < b.gap end; if a.zi ~= b.zi then return a.zi < b.zi end; return a.e[3] < b.e[3] end)
    local byZone = {}
    for i = 1, min(#pool, MAX_QUESTS) do local p = pool[i]; byZone[p.zi] = byZone[p.zi] or {}; table.insert(byZone[p.zi], p.e) end
    rows[#rows + 1] = { k = "sec", name = "Where to quest at level " .. level }
    for zi, z in ipairs(q.zones) do
        rows[#rows + 1] = { k = "zone", name = z.name, sub = z.hub and ("Hub: " .. z.hub) or "", val = string.format("lvl %d-%d", z.levels[1], z.levels[2]), tip = { z.name, z.why } }
        table.sort(byZone[zi] or {}, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end; return a[3] < b[3] end)
        for _, e in ipairs(byZone[zi] or {}) do
            rows[#rows + 1] = { k = "quest", ind = 1, name = e[3], sub = e[4] and ("From " .. e[4]) or "", val = "lvl " .. e[1], tip = { e[3], e[5], e[4] and ("Start: " .. e[4] .. ", " .. z.name) or nil } }
        end
    end
    if #pool == 0 then rows[#rows + 1] = { k = "sec", name = type(d.zq) == "table" and "No quests listed for these zones" or "Update TorporSim_Guild from aggro.torpor.dk for quests" } end
    return { head = head, rows = rows }
end
-- 4.20: the levelling route pack (d.lroute, Ding's routes): your route's steps from the current one (Where.lua's rules), quest names shown,
-- 'Arrow' puts the next three on the map. Back / Next 10 page through the route.
function GD.LevelRouteModel(d, level, race, class, cursor)
    local W = ns.Where
    local J = ns.Journal
    local status = function(q) return J and J.QuestStatus and J.QuestStatus(q) or "todo" end
    local card = W and W.LevelRoute and W.LevelRoute(d.lroute, level, race, class, status, 3)
    if not card then return nil end
    local all = W.RouteNext(card.route, status, class, race, 400)
    local done = card.total - all.left
    local g = chardb()
    g.lcur = type(g.lcur) == "table" and g.lcur or {}
    local key = card.route.id
    local at = max(1, min(cursor or g.lcur[key] or 1, max(1, #all.steps)))
    local QG = ns.QuestGraph
    local Wy = ns.Way
    local rows = { { k = "sec", name = card.hub, sub = card.why },
        { k = "sec", name = "> Arrow: put the next steps on the map", tip = { "Arrow", "The next three steps' quest givers go on the map and the arrow walks you there" },
            fn = function() if Wy and Wy.PlanStart then Wy.PlanStart(card.route.n, W.RoutePins(card, d.qg)) end end } }
    for i = at, min(#all.steps, at + 39) do
        local e = all.steps[i]
        local kind, rest = e.t:match("^(%a[%a ]-):%s*(.*)$")
        local qn = e.q and QG and QG.Name(e.q)
        rows[#rows + 1] = { k = "step", name = rest or e.t, sub = (kind or "") .. (qn and not e.t:find(qn, 1, true) and ("  " .. qn) or ""), val = tostring(done + i),
            tip = e.q and { rest or e.t, (qn or ("quest " .. e.q)) .. " - " .. status(e.q) } or nil }
    end
    if #all.steps == 0 then rows[#rows + 1] = { k = "sec", name = "This part of the route is done" .. (card.nextName and (": next, " .. card.nextName) or "") } end
    local function move(delta) g.lcur[key] = max(1, min(max(1, #all.steps), at + delta)) end
    return { head = string.format("%s (lvl %d-%d), step %d of %d - %s", card.route.n, card.route.lo, card.route.hi, min(done + at, card.total), card.total, card.credit),
        rows = rows, btns = { { "Back", function() move(-PAGE) end }, { "Next 10", function() move(PAGE) end } } }
end
function GD.LevelModel(d, level, race, class, cursor)
    local lm = d.lroute and GD.LevelRouteModel(d, level, race, class, cursor)
    if lm then return lm end
    local pick
    for _, s in ipairs(d.route or {}) do
        if level >= s.lo and level <= s.hi and sectionFits(s.id, race, class) then pick = pick or s; if s.k == "speedrun" then pick = s; break end end
    end
    if not pick then
        for _, s in ipairs(d.route or {}) do if s.lo > level and sectionFits(s.id, race, class) and (not pick or s.lo < pick.lo) then pick = s end end
    end
    if not pick then return GD.BeyondRoute(d, level) end
    local g = chardb()
    g.cur = type(g.cur) == "table" and g.cur or {}
    local at = max(1, min(cursor or g.cur[pick.id] or 1, #pick.s))
    local rows = {}
    for i = at, min(#pick.s, at + 39) do
        local kind, rest = pick.s[i]:match("^(%a[%a ]-):%s*(.*)$")
        rows[#rows + 1] = { k = "step", name = rest or pick.s[i], sub = kind or "", val = tostring(i) }
    end
    local function move(delta) g.cur[pick.id] = max(1, min(#pick.s, at + delta)) end
    return { head = string.format("%s (lvl %d-%d), steps %d-%d of %d", pick.n, pick.lo, pick.hi, at, min(#pick.s, at + 39), #pick.s), rows = rows,
        btns = { { "Back", function() move(-PAGE) end }, { "Next 10", function() move(PAGE) end } } }
end

-- challenge tiers in page order, each with a one-line hint (the guild's players: sweats, time-poor parents, first timers, dad sweats)
GD.TIERS = { "Quick", "Steady", "Sweat", "Guild" }
GD.TIER_HINT = { Quick = "15-30 minutes: one short session does it", Steady = "An evening or two of normal play",
    Sweat = "A long grind for the sweats", Guild = "Everyone's progress counts together" }
local CHAL_ICON = { bgWins = "INV_BannerPVP_01", hk = "Ability_DualWield", pvpRank = "INV_BannerPVP_02", exalted = "Spell_Holy_HolyBolt",
    reputation = "Spell_Holy_HolyBolt", level = "INV_Misc_Book_09", quests = "INV_Misc_Note_01", dungeonQuests = "INV_Misc_Note_01",
    zoneQuests = "INV_Misc_Note_01", raidBosses = "INV_Misc_Head_Dragon_01", raidClears = "INV_Misc_Head_Dragon_01" }
-- the icon of a challenge rule: battleground, honor, reputation, quests, raid; any boss/dungeon rule a skull
function GD.ChalIcon(rule)
    local t = type(rule) == "table" and rule.type or ""
    if CHAL_ICON[t] then return CHAL_ICON[t] end
    if t:find("oss") or t:find("ungeon") or t:find("nstance") then return "INV_Misc_Bone_HumanSkull_01" end
    return "INV_Misc_QuestionMark"
end
-- card rows under section headings: sections in `list` order (unknown ones after, A-Z), each with its hint; open cards first,
-- done ones last, otherwise the input order
function GD.CardGroup(cards, field, list, hints)
    local order, by, rows = {}, {}, {}
    for i, k in ipairs(list) do order[k] = i end
    local tiers = {}
    for i, c in ipairs(cards) do
        local tier = tostring(c[field] or "Other")
        if not by[tier] then by[tier] = {}; tiers[#tiers + 1] = tier end
        c.i = i
        table.insert(by[tier], c)
    end
    table.sort(tiers, function(x, y) return (order[x] or 99) < (order[y] or 99) or ((order[x] or 99) == (order[y] or 99) and x < y) end)
    for _, tier in ipairs(tiers) do
        local l = by[tier]
        table.sort(l, function(x, y) if (x.done and 1 or 0) ~= (y.done and 1 or 0) then return not x.done end return x.i < y.i end)
        rows[#rows + 1] = { k = "sec", name = tier, sub = hints[tier] }
        for _, c in ipairs(l) do rows[#rows + 1] = c end
    end
    return rows
end
function GD.ChalGroup(cards) return GD.CardGroup(cards, "tier", GD.TIERS, GD.TIER_HINT) end
GD.ACH_CATS = { "Levelling", "Dungeons", "Dungeons & Raids", "Raids", "PvP", "Reputation", "Road to 100%", "Statistics", "Guild life", "Account", "Meta" }
GD.ACH_HINT = { Levelling = "Character levels", Dungeons = "5-man bosses and full clears", ["Dungeons & Raids"] = "Boss kills anywhere",
    Raids = "Raid bosses and clears", PvP = "Battlegrounds and honor", Reputation = "Faction standings", ["Road to 100%"] = "Zones and quests done",
    Statistics = "Lifetime counters", ["Guild life"] = "Things we do together", Account = "Across all your characters", Meta = "Earn other achievements" }

-- F098 guild bingo: the server sends the 9-cell card with the guild's summed progress; the 8 lines (3 rows, 3 cols, 2 diagonals) are recomputed here
local BINGO_LINES = { { 0, 1, 2 }, { 3, 4, 5 }, { 6, 7, 8 }, { 0, 3, 6 }, { 1, 4, 7 }, { 2, 5, 8 }, { 0, 4, 8 }, { 2, 4, 6 } }
function GD.BingoLines(cells)
    local n = 0
    for _, l in ipairs(BINGO_LINES) do
        if cells[l[1] + 1].done and cells[l[2] + 1].done and cells[l[3] + 1].done then n = n + 1 end
    end
    return n
end
-- the card as challenges-page rows: one section heading with the summary, then the nine cells in row-major order
function GD.BingoRows(b, sync)
    if type(b) ~= "table" or type(b.cells) ~= "table" or #b.cells ~= 9 then return nil end
    local done = 0
    for _, c in ipairs(b.cells) do if c.done then done = done + 1 end end
    local rows = { { k = "sec", name = "Guild bingo" .. (b.key and (" \194\183 " .. tostring(b.key)) or ""),
        sub = string.format("%d/9 cells \194\183 %d/8 lines%s", done, GD.BingoLines(b.cells), b.bingo and " \194\183 Bingo!" or (b.full and " \194\183 Full card!" or "")) } }
    for _, c in ipairs(b.cells) do
        local have, need = tonumber(c.have) or 0, tonumber(c.need) or 0
        local isDone = c.done and true or false
        rows[#rows + 1] = { k = "chal", name = tostring(c.name or c.id or "?"), sub = c.desc, val = string.format("%d/%d", min(have, need), need),
            done = isDone, have = have, need = need, state = isDone and "done" or (have > 0 and "active" or "new"), tier = "Guild", bingo = true,
            icon = GD.ChalIcon({ type = "bingo" }), sync = sync,
            tip = { tostring(c.name or c.id), c.desc, "Guild total - the same card for everyone" } }
    end
    return rows
end

function GD.ChallengeModel(d, kind, t, cur, base)
    local C = ns.Updates and ns.Updates.Challenges and ns.Updates.Challenges(d.chal) or d.chal or {}
    local no = kind == "month" and GD.MonthNo(t) or GD.WeekNo(t)
    local ids = C[kind] and C[kind][no]
    local reset = kind == "month" and GD.MonthEnd(t) or GD.NextReset(t)
    local btns = { { "Week", function() GD.state.period = "week" end }, { "Month", function() GD.state.period = "month" end } }
    if type(ids) ~= "table" then return { head = "No challenge data for this period: update TorporSim_Guild from aggro.torpor.dk", rows = {}, btns = btns } end
    local b = base and base[kind]
    local baseC = b and b.no == no and GD.Counters(b.e, b.lvl, d.ri) or nil
    -- values the game cannot count come from the site: say when it last synced
    local U, sync = ns.Updates, nil
    local last = U and U.Newest and U.Newest() or 0
    if last > 0 then sync = (_G.date or os.date)("%d %b %H:%M", last) elseif d.meta and d.meta.build then sync = tostring(d.meta.build) end
    local cards, done, site = {}, 0, 0
    for _, id in ipairs(ids) do
        local c = C.pool and C.pool[id]
        if c then
            local have, need
            if baseC then have, need = GD.Have(c.r, cur, baseC, d.ri) end
            local val, isDone, state = "site sync", false, "site"
            if have then
                isDone = have >= need; have = min(have, need); val = string.format("%d/%d", have, need)
                state = isDone and "done" or have > 0 and "active" or "new"
                if isDone then done = done + 1 end
            else site = site + 1 end
            cards[#cards + 1] = { k = "chal", name = c.n, sub = c.d, val = val, done = isDone, have = have, need = need or tonumber(c.r and c.r.n),
                state = state, tier = c.t, guild = c.t == "Guild", icon = GD.ChalIcon(c.r), sync = not have and sync or nil, p = c.p,
                tip = { c.n, c.d, have and nil or ("Counted on aggro.torpor.dk" .. (sync and (" (last sync " .. sync .. ")") or "")) } }
        end
    end
    local label = kind == "month" and "This month" or "This week"
    local rows = GD.ChalGroup(cards)
    local bg = GD.BingoRows(C.bingo, sync) -- the guild's 3x3 card leads the page when the server sent it
    if bg then for i = #bg, 1, -1 do table.insert(rows, 1, bg[i]) end end
    return { head = string.format("%s \194\183 resets in %s", label, GD.Dur(reset - t)), rows = rows, btns = btns, period = kind,
        sum = string.format("%d of %d done", done, #cards) .. (site > 0 and string.format(" \194\183 %d update from the site", site) or "") }
end

function GD.AchModel(d, cur)
    local list, more = {}, 0
    for _, a in ipairs(d.ach or {}) do
        local have, need = GD.AchHave(a.r, cur)
        if have then list[#list + 1] = { a = a, have = min(have, need), need = need, f = have >= need and -1 or have / need } else more = more + 1 end
    end
    -- closest first, then not started, earned last (f = -1); CardGroup keeps that order inside each category
    table.sort(list, function(x, y) if x.f ~= y.f then return x.f > y.f end; return x.a.id < y.a.id end)
    local cards, earned, pts = {}, 0, 0
    for i = 1, min(#list, 60) do
        local e = list[i]
        local state = e.f < 0 and "done" or e.have > 0 and "active" or "new"
        if state == "done" then earned = earned + 1; pts = pts + (tonumber(e.a.p) or 0) end
        cards[#cards + 1] = { k = "ach", name = e.a.n, sub = e.a.d, val = string.format("%d/%d", e.have, e.need), have = e.have, need = e.need, state = state,
            done = state == "done", cat = e.a.c, tier = e.a.t, p = e.a.p, tip = { e.a.n, e.a.d, tostring(e.a.p or 0) .. " points - " .. tostring(e.a.c) } }
    end
    return { head = "Guild feats you earn by playing: levels and boss kills count here in game", rows = GD.CardGroup(cards, "cat", GD.ACH_CATS, GD.ACH_HINT),
        sum = string.format("%d of %d earned", earned, #cards) .. (pts > 0 and string.format(" \194\183 %d points", pts) or "")
            .. (more > 0 and string.format(" \194\183 %d more tracked on aggro.torpor.dk", more) or "") }
end

---------------------------------------------------------------- calendar: a Monday-first month grid and the events of each local day
local function ldate(fmt, t) return (_G.date or os.date)(fmt, t) end
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
function GD.DayKey(y, m, d) return y * 10000 + m * 100 + d end
function GD.KeyOf(t) local p = ldate("*t", t); return GD.DayKey(p.year, p.month, p.day) end
function GD.MonthShift(y, m, n) local i = y * 12 + (m - 1) + n; return floor(i / 12), i % 12 + 1 end
function GD.DaysIn(y, m) local ny, nm = GD.MonthShift(y, m, 1); return dfc(ny, nm, 1) - dfc(y, m, 1) end
function GD.FirstWeekday(y, m) return (dfc(y, m, 1) + 3) % 7 + 1 end -- Mon = 1 .. Sun = 7 (1970-01-01 was a Thursday)
-- week rows (4-6) of 7 cells from the Monday on or before the 1st to the Sunday on or after the last: { y, m, d, key, inMonth }
function GD.MonthGrid(y, m)
    local first, n = GD.FirstWeekday(y, m), GD.DaysIn(y, m)
    local nrows = math.ceil((first - 1 + n) / 7)
    local py, pm = GD.MonthShift(y, m, -1)
    local ny, nm = GD.MonthShift(y, m, 1)
    local pn, cells = GD.DaysIn(py, pm), {}
    for i = 1, nrows * 7 do
        local cy, cm, cd, inside = y, m, i - first + 1, true
        if cd < 1 then cy, cm, cd, inside = py, pm, pn + cd, false elseif cd > n then cy, cm, cd, inside = ny, nm, cd - n, false end
        cells[i] = { y = cy, m = cm, d = cd, key = GD.DayKey(cy, cm, cd), inMonth = inside }
    end
    return { y = y, m = m, title = MONTHS[m] .. " " .. y, first = first, days = n, rows = nrows, cells = cells }
end
-- multi-day events (listed on 2+ days of by) as bars per week row: { { segs = { { ev, c0, c1, lane, head } }, more } }.
-- A bar wraps at the week edge (a new segment per row); lanes are packed greedily (earliest start, longest first), at most cap per week.
function GD.WeekLanes(cells, by, cap)
    local cnt, weeks = {}, {}
    for _, l in pairs(by) do for _, it in ipairs(l) do cnt[it.ev] = (cnt[it.ev] or 0) + 1 end end
    for w = 1, floor(#cells / 7) do
        local segs, seen = {}, {}
        for col = 1, 7 do
            for _, it in ipairs(by[cells[(w - 1) * 7 + col].key] or {}) do
                local e, sg = it.ev, seen[it.ev]
                if cnt[e] > 1 then
                    if sg and sg.c1 == col - 1 then sg.c1 = col
                    elseif not sg then sg = { ev = e, c0 = col, c1 = col, head = it.first }; seen[e] = sg; segs[#segs + 1] = sg end
                end
            end
        end
        table.sort(segs, function(a, b)
            if a.c0 ~= b.c0 then return a.c0 < b.c0 end
            if a.c1 ~= b.c1 then return a.c1 > b.c1 end
            return tostring(a.ev.title) < tostring(b.ev.title)
        end)
        local ends, out, more = {}, {}, 0
        for _, sg in ipairs(segs) do
            for l = 1, cap do
                if (ends[l] or 0) < sg.c0 then ends[l] = sg.c1; sg.lane = l; out[#out + 1] = sg; break end
            end
            if not sg.lane then more = more + 1 end
        end
        weeks[w] = { segs = out, more = more, lanes = #ends }
    end
    return weeks, cnt
end
-- bar label: "Call to Arms: Warsong Gulch" -> "CtA: Warsong", "Feast of Winter Veil" -> "Winter Veil"
function GD.ShortTitle(s)
    s = tostring(s):gsub("^Call to Arms: ", "CtA: "):gsub("^Feast of ", "")
    return (s:gsub(" Gulch$", ""):gsub(" Basin$", ""):gsub(" Valley$", ""))
end
local function civil(dn) local p = ldate("!*t", dn * DAY); return p.year, p.month, p.day end
function GD.MondayOf(y, m, d) local dn = dfc(y, m, d); return dn - (dn + 3) % 7 end -- day number (since 1970) of that week's Monday
-- n week rows from the Monday ws (a day number): same cell shape as MonthGrid, every cell "in" the window; title "7 - 20 Dec 2026"
function GD.WeekGrid(ws, n)
    local cells = {}
    for i = 1, n * 7 do
        local y, m, d = civil(ws + i - 1)
        cells[i] = { y = y, m = m, d = d, key = GD.DayKey(y, m, d), inMonth = true }
    end
    local a, b = cells[1], cells[#cells]
    local title
    if a.y ~= b.y then title = string.format("%d %s %d - %d %s %d", a.d, MONTHS[a.m]:sub(1, 3), a.y, b.d, MONTHS[b.m]:sub(1, 3), b.y)
    elseif a.m ~= b.m then title = string.format("%d %s - %d %s %d", a.d, MONTHS[a.m]:sub(1, 3), b.d, MONTHS[b.m]:sub(1, 3), b.y)
    else title = string.format("%d - %d %s %d", a.d, b.d, MONTHS[b.m]:sub(1, 3), b.y) end
    return { title = title, rows = n, cells = cells, ws = ws }
end
-- calendar state { view = "weeks"|"month", y, m (month view), ws (weeks view), sel }: n = 0 jumps to today (selected),
-- else moves n weeks or n months (selection cleared)
function GD.CalNav(st, n, t)
    if n == 0 or not st.y then
        local p = ldate("*t", t or now())
        st.y, st.m, st.sel = p.year, p.month, GD.DayKey(p.year, p.month, p.day)
        st.ws = GD.MondayOf(p.year, p.month, p.day)
    elseif st.view == "month" then
        st.y, st.m = GD.MonthShift(st.y, st.m, n); st.sel = nil
    else
        st.ws = st.ws + 7 * n; st.sel = nil
    end
    return st
end
-- the next n events after t (EU resets and the monthly renew left out: the strip has them), soonest first
function GD.NextUp(events, t, n)
    local list = {}
    for _, e in ipairs(events) do if e.start > t and e.kind ~= "reset" and e.kind ~= "renew" then list[#list + 1] = e end end
    table.sort(list, function(a, b) if a.start ~= b.start then return a.start < b.start end return tostring(a.title) < tostring(b.title) end)
    local out = {}
    for i = 1, min(n, #list) do
        local e = list[i]
        out[i] = { ev = e, when = ldate(e.allDay and "%a %d %b" or "%a %d %b %H:%M", e.start), left = "in " .. GD.Dur(e.start - t) }
    end
    return out
end
-- a chip's text: "19:30 Onyxia's Lair" (all-day events: the title only)
function GD.ChipText(it)
    local e = it.ev
    return (e.allDay and "" or ldate("%H:%M", e.start) .. " ") .. tostring(e.title)
end
-- events -> { [dayKey] = { { ev, first }, ... } } on the local clock, sorted by start; an event spanning days is listed on each (62 max)
function GD.ByDay(events)
    local by = {}
    for _, e in ipairs(events or {}) do
        local s = tonumber(e.start)
        if s then
            local f, cur, last = max(s, tonumber(e["end"]) or s), s, nil
            for _ = 1, 64 do
                local p = ldate("*t", cur)
                local k = GD.DayKey(p.year, p.month, p.day)
                if k ~= last then -- a DST day can land twice on one date
                    by[k] = by[k] or {}
                    by[k][#by[k] + 1] = { ev = e, first = last == nil }
                    last = k
                end
                cur = cur - (p.hour * 3600 + p.min * 60 + p.sec) + DAY -- next local midnight
                if cur >= f then break end
            end
        end
    end
    for _, l in pairs(by) do table.sort(l, function(a, b) if a.ev.start ~= b.ev.start then return a.ev.start < b.ev.start end return tostring(a.ev.title) < tostring(b.ev.title) end) end
    return by
end
GD.CAL_LABEL = { raid = "Raid", guild = "Guild event", pvp = "PvP", holiday = "Holiday", other = "Event", reset = "Raid reset", renew = "Challenges" }
-- every event between from and to (unix s): EU resets, monthly renew, raid nights, the game calendar (cal) and the site's events (site)
-- { title, kind = raid|guild|pvp|holiday|other|reset|renew, start, end?, desc?, allDay? }
function GD.CalEvents(d, from, to, cal, site)
    local out = {}
    local function add(e) if e.start <= to and (tonumber(e["end"]) or e.start) >= from then out[#out + 1] = e end end
    local r = GD.NextReset(from - 1)
    while r <= to do add({ title = "EU raid reset", kind = "reset", start = r, desc = "Wednesday 07:00 UTC" }); r = r + WEEK end
    local mo = GD.MonthEnd(from - 1)
    while mo <= to do add({ title = "Monthly challenges renew", kind = "renew", start = mo, desc = "the 1st, Danish time" }); mo = GD.MonthEnd(mo) end
    local want = {}
    for _, k in ipairs(type(d) == "table" and d.meta and type(d.meta.nights) == "table" and d.meta.nights or {}) do want[DOW[k] or 0] = true end
    if next(want) then
        local p = ldate("*t", from)
        local x = from + (12 - p.hour) * 3600 - p.min * 60 - p.sec -- local noon
        while x <= to do
            if want[ldate("*t", x).wday] then add({ title = "Raid night", kind = "raid", start = x, allDay = true, desc = "Time by poll: sign up on aggro.torpor.dk" }) end
            x = x + DAY
        end
    end
    for _, e in ipairs(type(cal) == "table" and cal or {}) do
        if type(e) == "table" and tonumber(e.start) then
            add({ title = tostring(e.title), kind = e.kind == "raidreset" and "reset" or GD.CAL_LABEL[e.kind] and e.kind or "other", start = e.start, ["end"] = tonumber(e["end"]), icon = e.icon, desc = type(e.desc) == "string" and e.desc or nil })
        end
    end
    for _, e in ipairs(type(site) == "table" and site or {}) do
        local k = tostring(e.kind or ""):lower()
        add({ title = e.title, kind = k:find("raid", 1, true) and "raid" or k:find("pvp", 1, true) and "pvp" or "guild", start = tonumber(e.start),
            ["end"] = tonumber(e["end"]), desc = e.desc or e.description or e.text })
    end
    return out
end
-- time column of one day entry: "20:00", "all day" or "until 13 Dec" on the later days of a long event
function GD.CalTime(it)
    local e = it.ev
    if e.allDay then return "all day" end
    if not it.first then return "until " .. ldate("%d %b", e["end"] or e.start) end
    return ldate("%H:%M", e.start)
end

function GD.CalendarModel(d, t, cal)
    GD.state.cal = GD.state.cal or {}
    local st = GD.state.cal
    if not st.view then local S = ns.Settings; st.view = S and S.Get and S.Get("calendarMonth") and "month" or "weeks" end
    if not st.y then GD.CalNav(st, 0, t) end
    local g = st.view == "month" and GD.MonthGrid(st.y, st.m) or GD.WeekGrid(st.ws, 2)
    g.view = st.view
    local c1, c42 = g.cells[1], g.cells[#g.cells]
    local from, to = dfc(c1.y, c1.m, c1.d) * DAY - 14 * 3600, (dfc(c42.y, c42.m, c42.d) + 1) * DAY + 14 * 3600
    local U = ns.Updates
    local site = U and U.SiteEvents and U.SiteEvents() or {}
    local WB, calDay = ns.WorldBuffs, cal -- F050: the day list (not "Next up") also logs the world buff drop warnings seen or relayed
    if WB and WB.CalEvents then
        calDay = {}
        for _, e in ipairs(type(cal) == "table" and cal or {}) do calDay[#calDay + 1] = e end
        for _, e in ipairs(WB.CalEvents()) do calDay[#calDay + 1] = e end
    end
    local by = GD.ByDay(GD.CalEvents(d, from, to, calDay, site))
    local weeks, cnt = GD.WeekLanes(g.cells, by, 3)
    g.weeks = weeks
    local today = GD.KeyOf(t)
    local sel, inGrid = st.sel, false
    for _, c in ipairs(g.cells) do
        c.all, c.items = by[c.key] or {}, {} -- items: the one-day events drawn as chips (multi-day ones are week bars)
        for _, it in ipairs(c.all) do if cnt[it.ev] == 1 then c.items[#c.items + 1] = it end end
        c.today = c.key == today
        if c.key == sel then inGrid = true end
    end
    if not inGrid then sel = st.view == "month" and GD.DayKey(st.y, st.m, 1) or g.cells[1].key; for _, c in ipairs(g.cells) do if c.today then sel = today end end end
    g.today, g.sel = today, sel
    -- the short strip: the two countdowns (from now, whatever month is shown)
    local reset = GD.NextReset(t)
    g.next = GD.NextUp(GD.CalEvents(d, t, t + 60 * DAY, cal, site), t, 5)
    local head = string.format("Raid reset %s, in %s  \194\183  Challenges renew in %s", ldate("%a %H:%M", reset), GD.Dur(reset - t), GD.Dur(GD.MonthEnd(t) - t))
    -- the day popup: the selected day's events only
    local sy, sm, sd = floor(sel / 10000), floor(sel / 100) % 100, sel % 100
    local rows = { { k = "sec", name = ldate("!%A %d %B %Y", dfc(sy, sm, sd) * DAY + 12 * 3600) } }
    for _, it in ipairs(by[sel] or {}) do
        local e, lab = it.ev, GD.CAL_LABEL[it.ev.kind] or "Event"
        local tm = GD.CalTime(it)
        rows[#rows + 1] = { k = "cal", name = tostring(e.title), sub = lab .. (e.desc and (" - " .. tostring(e.desc)) or ""), val = tm, kind = e.kind,
            tip = { tostring(e.title), lab .. ", " .. tm, e.desc and tostring(e.desc) or nil } }
    end
    -- raid sign-ups of that day (Raid.lua Summaries, the signed "signups" update): counts, roles, my state, who signed; bounded, no window of its own
    local sums = ns.Raid and ns.Raid.Summaries and select(2, pcall(ns.Raid.Summaries))
    for _, s in ipairs(type(sums) == "table" and sums or {}) do
        if GD.KeyOf(s.start) == sel then
            local Th = ns.Theme
            local WORD = { yes = "accepted", maybe = "tentative", no = "declined" }
            rows[#rows + 1] = { k = "sec", name = "Sign-ups: " .. s.event .. " " .. ldate("%H:%M", s.start) }
            rows[#rows + 1] = { k = "cal", name = string.format("%.0f accepted, %.0f tentative, %.0f declined", s.counts.yes, s.counts.maybe, s.counts.no), sub = "" }
            rows[#rows + 1] = { k = "cal", name = string.format("Tank %.0f, Healer %.0f, Melee %.0f, Ranged %.0f", s.roles.tank, s.roles.healer, s.roles.melee, s.roles.ranged), sub = "not counting declined" }
            rows[#rows + 1] = { k = "cal", name = "You: " .. (s.mine and WORD[s.mine] or "not signed up"), sub = "", me = s.mine and true or nil }
            for _, r in ipairs(s.rows) do
                local tag = Th and Th.RoleTag and Th.RoleTag(({ tank = "TANK", healer = "HEALER", melee = "DAMAGER", ranged = "DAMAGER" })[r.role], 12) or ""
                rows[#rows + 1] = { k = "cal", name = tag .. r.who, sub = tostring(r.cls or ""):lower():gsub("^%l", string.upper), val = WORD[r.status] }
            end
        end
    end
    if #rows == 1 then rows[2] = { k = "cal", name = "Nothing on this day", sub = "" } end
    -- the "Site" popup: the site's other rows (my sign-ups, orders, news, ladder)
    local srows = {}
    for _, r in ipairs(U and U.CalendarRows and U.CalendarRows(t, true) or {}) do srows[#srows + 1] = r end
    -- the builder cannot read the site's events (they live in its database): they come with TorporSync or the signed site updates
    if #site == 0 then srows[#srows + 1] = { k = "sec", name = "Guild events arrive with TorporSync or the next TorporSim_Guild download" } end
    if #srows == 0 then srows[1] = { k = "cal", name = "No site news yet", sub = "" } end
    return { head = head, grid = g, rows = rows, site = srows }
end

-- F101 reputation race + class war (Rep race tab): the signed "rep" update (server/sync.js repOf -> rep-race.js) carries flat
-- standing rows "who:tier:value:max:standing" per faction, because cut() drops objects 4 levels deep. Same standing names as the
-- site (site/guild/rep-race.js STAND). Only opt-in characters ever reach the server, guild members by name.
local REP_STAND = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
function GD.RepRaceModel(d)
    local U, sync = ns.Updates, nil
    local last = U and U.Newest and U.Newest() or 0
    if last > 0 then sync = (_G.date or os.date)("%d %b %H:%M", last) end
    local r = type(d) == "table" and d or nil
    local race = r and type(r.race) == "table" and r.race or nil
    local cw = r and type(r.classWar) == "table" and r.classWar or nil
    if not race and not cw then return { head = "Reputation race: no opt-in progress synced yet - export your guild progress from aggro.torpor.dk", rows = {}, btns = {}, sum = "" } end
    local rows = { { k = "sec", name = "Reputation race",
        sub = string.format("%d contributors \194\183 floor %d", tonumber(r.contributors) or 0, tonumber(r.min) or 5) } }
    for _, f in ipairs(race or {}) do
        if type(f) == "table" and type(f.e) == "table" then
            rows[#rows + 1] = { k = "sec", name = tostring(f.faction or "?"), sub = string.format("%d standings", #f.e) }
            for _, s in ipairs(f.e) do
                local who, tier, value, max, standing = tostring(s):match("^([^:]*):(%d+):(%d+):(%d+):(.*)$")
                if who and #who > 0 then
                    local t = min(7, tonumber(tier) or 0)
                    local have, need = tonumber(value) or 0, tonumber(max) or 0
                    local isDone = t >= 7
                    rows[#rows + 1] = { k = "chal", name = who, sub = (standing ~= "" and standing or REP_STAND[t + 1]),
                        val = string.format("%d/%d", min(have, need), need), done = isDone, have = have, need = need, guild = true,
                        state = isDone and "done" or (have > 0 and "active" or "new"), tier = "Guild",
                        icon = GD.ChalIcon({ type = "reputation" }), sync = sync,
                        tip = { who, tostring(f.faction or "?"), "Opt-in guild reputation - the same board for everyone" } }
                end
            end
        end
    end
    if cw and #cw > 0 then
        rows[#rows + 1] = { k = "sec", name = "Class war", sub = string.format("%d classes with 2+ contributors", #cw) }
        for _, c in ipairs(cw) do
            if type(c) == "table" then
                local mem, ex = tonumber(c.members) or 0, tonumber(c.exalted) or 0
                local name = tostring(c.class or "?")
                name = name:gsub("^%l", string.upper)
                rows[#rows + 1] = { k = "chal", name = name, sub = string.format("%d members \194\183 %d exalted \194\183 %d standings", mem, ex, tonumber(c.factions) or 0),
                    val = string.format("%d/%d", min(ex, mem), mem), done = mem > 0 and ex >= mem, have = ex, need = mem, guild = true,
                    state = (mem > 0 and ex >= mem) and "done" or (ex > 0 and "active" or "new"), tier = "Guild",
                    icon = GD.ChalIcon({ type = "reputation" }), sync = sync,
                    tip = { name, "Class war: exalted standings per class, 2+ contributors only" } }
            end
        end
    end
    return { head = "Reputation race (F101 parity with the site)", rows = rows, btns = {},
        sum = string.format("%d contributors", tonumber(r.contributors) or 0) }
end

-- F101 guild yearbook (Yearbook tab): the signed "yearbook" update (server/sync.js yearbookOf -> yearbook.js) carries the milestones
-- kept beyond the 30-day TTL, newest first. One section per milestone kind; the co-killer list of a first kill travels as the card's sub.
local YB_SEC = { level60 = "Level 60", firstkill = "First kills", raidclear = "Raid clears", loot = "Loot awards" }
local YB_ORDER = { "level60", "firstkill", "raidclear", "loot" }
local YB_ICON = { level60 = "INV_Misc_Book_09", firstkill = "INV_Misc_Head_Dragon_01", raidclear = "INV_Misc_Head_Dragon_01", loot = "INV_Misc_Coin_01" }
function GD.YearbookModel(d)
    local U, sync = ns.Updates, nil
    local last = U and U.Newest and U.Newest() or 0
    if last > 0 then sync = (_G.date or os.date)("%d %b %H:%M", last) end
    -- only well-formed rows of a known kind, in the server's newest-first order; unknown kinds never render
    local kept, n = {}, 0
    for _, r in ipairs(type(d) == "table" and type(d.rows) == "table" and d.rows or {}) do
        if type(r) == "table" and YB_SEC[r.kind] then kept[#kept + 1] = r; n = n + 1 end
    end
    if n == 0 then return { head = "Yearbook: no milestones synced yet - the guild's kept records (level 60, first kills, raid clears, loot awards) appear here", rows = {}, btns = {}, sum = "" } end
    local out = { { k = "sec", name = "Yearbook", sub = string.format("%d milestones", n) } }
    for _, kind in ipairs(YB_ORDER) do
        local cnt = 0
        for _, r in ipairs(kept) do if r.kind == kind then cnt = cnt + 1 end end
        if cnt > 0 then
            out[#out + 1] = { k = "sec", name = YB_SEC[kind], sub = string.format("%d kept", cnt) }
            for _, r in ipairs(kept) do
                if r.kind == kind then
                    local at = tonumber(r.at) or 0
                    local date = at > 0 and (_G.date or os.date)("%d %b %Y", at) or ""
                    local who = tostring(r.name or "")
                    local name, sub, val
                    if kind == "level60" then
                        name, sub, val = (who ~= "" and who or tostring(r.detail or "?")), date, "Lv 60"
                    elseif kind == "firstkill" then
                        name, sub = tostring(r.detail or "?"), (who ~= "" and who or "First kill")
                    elseif kind == "raidclear" then
                        name, sub = tostring(r.detail or "?"), "Full clear"
                    else
                        local itemId = tostring(r.detail or ""):match("^(%d+)")
                        name, sub = itemId and ("Item #" .. itemId) or tostring(r.detail or "?"), (who ~= "" and who or "Loot award")
                    end
                    out[#out + 1] = { k = "chal", name = name, sub = sub, val = val, done = true, have = 1, need = 1, guild = true,
                        state = "done", tier = "Guild", icon = YB_ICON[kind], sync = sync,
                        tip = { name, sub, "Guild record kept beyond the 30-day purge - aggro.torpor.dk yearbook" } }
                end
            end
        end
    end
    return { head = "Yearbook", rows = out, btns = {}, sum = string.format("%d milestones", n) }
end

-- model of one page; nil + GD.INSTALL when the data addon is missing
function GD.Model(key, t)
    local d = GD.Data()
    if not d then return absent() end
    t = t or now()
    local level = playerLevel()
    local _, class = call("UnitClass", "player")
    local _, race = call("UnitRace", "player")
    class, race = tostring(class or "WARRIOR"), tostring(race or "Human")
    if key == "dungeons" then return GD.DungeonModel(d, level, GD.state.exp, nil, class, t)
    elseif key == "talents" then return GD.TalentModel(d, class)
    elseif key == "level" then
        local m = GD.LevelModel(d, level, race, class)
        return ns.Campfire and ns.Campfire.Fold and ns.Campfire.Fold(m) or m -- F153: camp planner sections behind the route's first row
    elseif key == "challenges" or key == "achievements" then
        local cur = GD.Counters(GD.Ents(), level, d.ri)
        if key == "achievements" then return GD.AchModel(d, cur) end
        return GD.ChallengeModel(d, GD.state.period, t, cur, chardb().base)
    elseif key == "calendar" then return GD.CalendarModel(d, t, type(_G.TorporSimDB) == "table" and _G.TorporSimDB.calendar)
    elseif key == "repace" then
        local u = ns.Updates and ns.Updates.Get and ns.Updates.Get("rep")
        return GD.RepRaceModel(u and u.d)
    elseif key == "ybook" then
        local u = ns.Updates and ns.Updates.Get and ns.Updates.Get("yearbook")
        return GD.YearbookModel(u and u.d)
    end
    return absent()
end

---------------------------------------------------------------- features: item tooltip, quest tooltip, zone lore toast, slash
-- item tooltips: Tooltip.lua owns the one item hook; its "source" provider carries the drop/source lines
local hooked
function GD.HookTooltips()
    if hooked then return end
    hooked = true
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType and E.TooltipDataType.Quest then
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Quest, function(tip, data)
            pcall(function() if tip == _G.GameTooltip then GD.AddQuestLines(tip, data and data.id) end end)
        end)
    end
    -- quest log rows (classic quest log and the map quest log): post-hooks only
    for _, fn in ipairs({ "QuestMapLogTitleButton_OnEnter", "QuestLogTitleButton_OnEnter" }) do
        if type(_G[fn]) == "function" and _G.hooksecurefunc then
            pcall(_G.hooksecurefunc, fn, function(self)
                pcall(function()
                    local id = self.questID
                    if not id and self.questLogIndex and _G.C_QuestLog and _G.C_QuestLog.GetQuestIDForLogIndex then id = _G.C_QuestLog.GetQuestIDForLogIndex(self.questLogIndex) end
                    GD.AddQuestLines(_G.GameTooltip, id)
                end)
            end)
        end
    end
end
function GD.AddQuestLines(tip, qid)
    if not opt("guildQuests") or not tip or not qid then return end
    local lines = GD.QuestLines(qid)
    if not lines then return end
    tip:AddLine(" ")
    for i, l in ipairs(lines) do tip:AddLine((i == 1 and "|cffF0B938TorporSim|r " or "") .. l, 0.6, 0.63, 0.68, true) end
    if tip.Show then tip:Show() end
end

-- once per zone per character; bounded
function GD.ZoneToast(zone)
    if not opt("guildLore") or not zone or zone == "" then return false end
    local g = chardb()
    g.zones = type(g.zones) == "table" and g.zones or {}
    if g.zones[zone] then return false end
    local text = GD.Lore(zone)
    if not text then return false end
    local n = 0
    for _ in pairs(g.zones) do n = n + 1 end
    if n >= 200 then g.zones = {} end
    g.zones[zone] = true
    local T = ns.Theme
    if T and T.Toast then T.Toast(zone, fit(text, 130), opt("reduceMotion"), T.MEDIA .. "page_map.tga") end
    return true
end
local pendingZone
function GD.OnEvent(e)
    if (e == "PLAYER_ENTERING_WORLD" or e == "PLAYER_REGEN_ENABLED") and ns.Updates and ns.Updates.IngestSync and not (ns.Updates.ingested or inCombat()) then
        if GD.Installed() then GD.Data() end -- loads TorporSim_Guild (and with it TorporSimSync)
        pcall(ns.Updates.IngestSync)
    end
    if e == "PLAYER_ENTERING_WORLD" then
        GD.EnsureBase()
        if opt("guildDrops") or opt("guildQuests") then if GD.Installed() then GD.HookTooltips() end end
    end
    if e == "PLAYER_REGEN_ENABLED" then
        if pendingZone then local z = pendingZone; pendingZone = nil; GD.ZoneToast(z) end
        return
    end
    if e == "ZONE_CHANGED_NEW_AREA" or e == "PLAYER_ENTERING_WORLD" then
        if not GD.Installed() and not loaded() then return end
        local inInst = call("IsInInstance")
        if inInst then return end
        local zone = call("GetRealZoneText") or call("GetZoneText")
        if inCombat() then pendingZone = zone; return end
        if not GD.Data() then return end
        GD.ZoneToast(zone)
    end
end

function GD.Command(arg)
    arg = lc(arg)
    local U = ns.UI
    local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
    local fs = arg:match("^font%s*(%d+)")
    if fs then
        local v = ns.Settings and ns.Settings.Set and ns.Settings.Set("fontScale", tonumber(fs))
        if ns.Theme and ns.Theme.ApplyFontScale then ns.Theme.ApplyFontScale(v) end
        return say("font size " .. tostring(v) .. "%")
    end
    if arg == "status" or arg == "info" then
        local m = GD.Meta()
        return say(m and ("TorporSim_Guild data from " .. tostring(m.build) .. "; newer data: aggro.torpor.dk (Me page)") or GD.INSTALL)
    end
    if not GD.Data() then say(GD.INSTALL) end
    if U and U.Open then pcall(U.Open, "gdungeons") end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(GD.OnEvent, e) end)
        GD.frame = f
    end)
end
---------------------------------------------------------------- John tool (F300/F100): the week clock; the chronicle itself lives on the members-only site
if ns.Tools and ns.Tools.Register then
    ns.Tools.Register("guild.week", { kind = "read", desc = "The guild week number, seconds until the Wednesday 07:00 UTC reset, and the site page with this week's chronicle",
        returns = "{ week, resetIn, page }", run = function() local t = now(); return { week = GD.WeekNo(t), resetIn = GD.NextReset(t) - t, page = "#/week" } end })
end
return GD
