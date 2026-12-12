-- TorporSim: "Where next" page, the addon side of the site's "Where should I go next?" card. Below 60: questing zones for your level
-- (ns.Zones, Zones.lua; updates on level up), dungeons ranked by the imported plan's runs (expected upgrade), BoEs and world drops
-- (the Drop list's third area). At 60: attunements, dungeons, Forever's raids, BoEs. Every card has "+ Plan" (Way.lua plans); the
-- active plan is listed on top as a checklist. W.WhereToQuest is a port of site/guild/zones.js
-- whereToQuest and must give the same results (tests/where_test.lua checks a fixture made by the JS).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.Where = W

local MAX_LV, EARLY = 60, 2
local ENEMY = { Alliance = "Horde", Horde = "Alliance" }

-- zones (ns.Zones rows) -> {endgame = true} at 60, else {zones = the best `max` for `level`}: the faction's own and contested zones,
-- never the enemy's; best = the level about a third into the zone's band, own faction beats contested by one level.
-- o = {faction = "Alliance", max = 4, zoneLevels = {dungeon = {minEnter, recMin, recMax}}}
function W.WhereToQuest(zones, level, o)
    o = o or {}
    local faction, max, zl = o.faction or "Alliance", o.max or 4, o.zoneLevels or {}
    level = tonumber(level)
    if not level or level <= 0 then return { zones = {} } end
    if level >= MAX_LV then return { endgame = true, zones = {} } end
    local cand = {}
    for _, z in ipairs(zones or {}) do
        if z.faction ~= ENEMY[faction] and z.min - EARLY <= level and level <= z.max then
            local s = math.abs(level - (z.min + (z.max - z.min) / 3)) + (z.faction == faction and 0 or 1)
            cand[#cand + 1] = { z = z, s = s }
        end
    end
    table.sort(cand, function(a, b)
        if a.s ~= b.s then return a.s < b.s end
        if a.z.min ~= b.z.min then return a.z.min < b.z.min end
        return a.z.name < b.z.name
    end)
    local out = {}
    for i = 1, math.min(max, #cand) do
        local z = cand[i].z
        local hub
        for j = #z.hubs, 1, -1 do if z.hubs[j][2] <= level + EARLY then hub = z.hubs[j]; break end end
        hub = hub or z.hubs[1]
        local why = (z.faction == faction and (faction .. " zone") or "Contested zone (PvP realm)") .. "; "
            .. (level < z.min and "a level or two early, still doable" or level >= z.max - 1 and "nearly outgrown: finish the quests here and move on" or "right at your level")
        local nearby = {}
        for _, d in ipairs(z.dungeons or {}) do
            local l = zl[d]
            if l and l[1] <= level and level <= l[3] then nearby[#nearby + 1] = d end
        end
        out[#out + 1] = { id = z.id, name = z.name, levels = { z.min, z.max }, faction = z.faction, hub = hub and hub[1] or nil,
            why = why, nearby = nearby, forever = z.forever or nil, continent = z.continent }
    end
    return { zones = out }
end

---------------------------------------------------------------- the levelling route (guild data lroute: Ding's routes, GPL-3.0; 4.20)
local function has(list, v) for _, x in ipairs(list or {}) do if x == v then return true end end return false end
-- the route for your level and race: one that covers the level (the latest start wins: at 13 the 13-15 zone beats the 1-13 start),
-- else the next one up, else the last one below. Routes with races are only for those races.
function W.RoutePick(routes, level, race)
    level = tonumber(level) or 1
    local cover, up, below
    for _, r in ipairs(routes or {}) do
        if not r.races or has(r.races, race) then
            if r.lo <= level and level <= r.hi then if not cover or r.lo > cover.lo then cover = r end
            elseif r.lo > level then if not up or r.lo < up.lo then up = r end
            elseif not below or r.hi > below.hi then below = r end
        end
    end
    return cover or up or below
end
-- a step's text and fields: { t, q, w, kind = "accept" | "turnin" | "do" | nil }
local function stepOf(s)
    local e = type(s) == "table" and { t = s.t, q = s.q, w = s.w } or { t = tostring(s) }
    local k = e.t:match("^(%a[%a ]-):")
    e.kind = k == "Accept" and "accept" or k == "Turn in" and "turnin" or k == "Do" and "do" or nil
    return e
end
-- is the step for you? w = "Warrior/Warlock", "NightElf" or "Mage Human/Mage Gnome": "/" = or, space = and (Ding's conditions)
local function forMe(e, class, race)
    if not e.w then return true end
    local c, r = tostring(class or ""):lower(), tostring(race or ""):lower()
    for alt in tostring(e.w):gmatch("[^/]+") do
        local all = alt:find("%S") and true or false
        for tok in alt:gmatch("%S+") do tok = tok:lower(); if tok ~= c and tok ~= r then all = false end end
        if all then return true end
    end
    return false
end
W.ForMe = forMe -- F293: Guide.lua's Torpor guides use the same tags
-- a quest step is done: accept when the quest is in the log or done, turn in / do when it is done
local function stepDone(e, status)
    if not e.q then return false end
    local st = status(e.q)
    if e.kind == "accept" then return st ~= "todo" end
    return st == "done"
end
-- the next n steps of the route for you: after the last quest step already done (travel and tips in between stay in), other classes'
-- and races' steps left out. status(q) -> "done" | "log" | "todo". -> { at = route index of the first, steps = { {t, q, kind} }, left }
function W.RouteNext(route, status, class, race, n)
    n = n or 3
    local mine = {}
    for i, s in ipairs(route and route.s or {}) do local e = stepOf(s); if forMe(e, class, race) then e.i = i; mine[#mine + 1] = e end end
    local from = 1
    for k, e in ipairs(mine) do if stepDone(e, status) then from = k + 1 end end
    local out = {}
    for k = from, math.min(#mine, from + n - 1) do out[#out + 1] = mine[k] end
    return { at = out[1] and out[1].i or nil, steps = out, left = math.max(0, #mine - from + 1), total = #mine }
end
-- the Where next card: route, hub, why and the next steps; nil without the levelling data. lr = d.lroute
function W.LevelRoute(lr, level, race, class, status, n)
    local r = type(lr) == "table" and W.RoutePick(lr.r, level, race)
    if not r then return nil end
    local nx = W.RouteNext(r, status, class, race, n)
    level = tonumber(level) or 1
    local why = string.format("Levels %d-%d on the %s route; ", r.lo, r.hi, tostring(lr.n or "levelling"):match("^(%S+)") or "levelling")
        .. (level < r.lo and "a level or two early, still doable" or level >= r.hi and "nearly done here, the next part follows" or "right at your level")
    local nextName
    for _, x in ipairs(lr.r) do if x.id == r.next then nextName = x.n end end
    return { route = r, steps = nx.steps, at = nx.at, left = nx.left, total = nx.total, hub = r.hub or r.n, why = why, nextName = nextName,
        credit = (lr.credit or "") .. (lr.lic and (" (" .. lr.lic .. ")") or "") }
end
-- the arrow's pins for those steps: each pick-up at its quest giver (guild data qg starter points); with none known, the route's zone
function W.RoutePins(card, qg)
    local pins = {}
    local q, who = type(qg) == "table" and qg.q or {}, type(qg) == "table" and qg.who or {}
    for _, e in ipairs(card and card.steps or {}) do
        local w = e.q and q[e.q] and q[e.q].s and who[q[e.q].s]
        if w and tonumber(w[3]) then
            pins[#pins + 1] = { n = #pins + 1, zone = w[2], x = tonumber(w[3]), y = tonumber(w[4]), kind = e.kind == "turnin" and "turnin" or "pickup",
                label = e.t, q = e.q, where = w[1] .. ", " .. w[2] }
        end
    end
    if #pins == 0 and card and ns.Way and ns.Way.PlanZone then
        local zone = tostring(card.hub or ""):match("^([^:]+):") or card.route.n
        return ns.Way.PlanZone(zone, tostring(card.hub or ""):match(":%s*([^,]+)"))
    end
    return pins
end

---------------------------------------------------------------- zone exploration guide (F161; spec naowh-map-and-town.md "Unexplored areas")
-- ns.ExploreData[zone] = { { n = area name, x, y = percent of the zone map, k = "offsetX:offsetY" of its overlay } } is generated data (wago
-- WorldMapOverlay; not shipped yet: ExploreZone says so). The client lists the explored overlays: C_MapExplorationInfo.GetExploredMapTextures.
-- Nothing here leaves the client.
local function pcallv(f, ...) if type(f) ~= "function" then return nil end local ok, v = pcall(f, ...); if ok then return v end end
-- areas = the zone's overlay list, explored = the client's textures -> { done, total, pct, left = areas not explored, in data order }
function W.ExploreStatus(areas, explored)
    local seen = {}
    for _, t in ipairs(type(explored) == "table" and explored or {}) do
        if type(t) == "table" and tonumber(t.offsetX) and tonumber(t.offsetY) then seen[string.format("%.0f:%.0f", t.offsetX, t.offsetY)] = true end
    end
    local left, total = {}, 0
    for _, a in ipairs(type(areas) == "table" and areas or {}) do
        total = total + 1
        if not seen[a.k] then left[#left + 1] = a end
    end
    local done = total - #left
    return { done = done, total = total, pct = total > 0 and math.floor(done * 100 / total + 0.5) or 0, left = left }
end
-- the n areas closest to (x, y) (percent of the map); without a position the data's order
function W.ExploreNearest(left, x, y, n)
    local out = {}
    for i, a in ipairs(left or {}) do out[i] = { a = a, d = (x and y and tonumber(a.x) and tonumber(a.y)) and ((a.x - x) ^ 2 + (a.y - y) ^ 2) or 1e9 + i, i = i } end
    table.sort(out, function(p, q) if p.d ~= q.d then return p.d < q.d end return p.i < q.i end)
    local r = {}
    for i = 1, math.min(tonumber(n) or 3, #out) do r[i] = out[i].a end
    return r
end
local function playerZone()
    local C = _G.C_Map
    if not (C and type(C.GetBestMapForUnit) == "function") then return nil end
    local map = pcallv(C.GetBestMapForUnit, "player")
    local info = map and pcallv(C.GetMapInfo, map)
    return map, type(info) == "table" and info.name or nil
end
-- a zone's exploration: { zone, done, total, pct, next = { areas nearest you first, 3 } } or { zone, why }
function W.ExploreZone(zone, n)
    local pm, pname = playerZone()
    zone = zone or pname
    local map = pm and pname == zone and pm or (ns.Way and ns.Way.MapByName and ns.Way.MapByName(zone)) or nil
    if not (zone and map) then return { zone = zone, why = "unknown zone" } end
    local areas = type(ns.ExploreData) == "table" and ns.ExploreData[zone]
    if not areas then return { zone = zone, why = "no overlay list for this zone yet" } end
    local E = _G.C_MapExplorationInfo
    if not (E and type(E.GetExploredMapTextures) == "function") then return { zone = zone, why = "the game gives no exploration data" } end
    local s = W.ExploreStatus(areas, pcallv(E.GetExploredMapTextures, map))
    local px, py
    if pm == map and ns.Way and ns.Way.PlayerPos then local _, x, y = ns.Way.PlayerPos(); px, py = x, y end
    return { zone = zone, done = s.done, total = s.total, pct = s.pct, next = W.ExploreNearest(s.left, px, py, n or 3) }
end

-- the plan's dungeons, best expected upgrade first: {{zone, name, gain}} (zone 0, an old plan's empty run, is not a dungeon)
function W.Dungeons(p)
    local out = {}
    for _, r in ipairs(type(p) == "table" and p.runs or {}) do
        if r[1] and r[1] ~= 0 then
            local inst = ns.Instances and ns.Instances[r[1]]
            local name = (p.names and p.names.zone and p.names.zone[r[1]]) or (inst and inst[1]) or L["Unknown dungeon"]
            out[#out + 1] = { zone = r[1], name = name, gain = tonumber(r[2]) or 0 }
        end
    end
    table.sort(out, function(a, b) if a.gain ~= b.gain then return a.gain > b.gain end return a.name < b.name end)
    return out
end

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return ns.NoSecret and ns.NoSecret(a) or a end end
-- PLAYER_LEVEL_UP carries the new level before UnitLevel returns it
local function level() local l = tonumber(pc(_G.UnitLevel, "player")); if l and W.newLevel and W.newLevel > l then return W.newLevel end return l end
local function faction() local f = pc(_G.UnitFactionGroup, "player"); return (f == "Horde" or f == "Alliance") and f or "Alliance" end
function W.Now() return W.WhereToQuest(ns.Zones, level(), { faction = faction() }) end

---------------------------------------------------------------- F395: Grind picker + zone mob board (spec blackthornes-farmer 3.5)
-- Near-level mobs of this zone (the pack's mob rows + your own kill records) ranked by a style; a one-line lead for the farm run panel
-- (Session.lua); a skip list (bounded, in TorporSimCharDB.grind, owner only: it never leaves this character); click-to-target through a
-- secure button (attributes only out of combat; the skull is the secure raidtarget type, never SetRaidTarget from Lua).
W.GRIND = { window = { -3, 2 }, move = 0.2 }
W.STYLES = { { "gph", "Gold/h" }, { "gpk", "Gold/kill" }, { "xp", "XP speed" }, { "easy", "Easy" }, { "new", "New" } }
W.SKIP_CAP = 40 -- mobs, and zones, each
local function validStyle(s) for _, x in ipairs(W.STYLES) do if x[1] == s then return true end end return false end

-- XP one kill gives at your level (the classic level-difference rule, our own numbers): 0 for grey mobs
function W.XPKill(mobLevel, level)
    local m, p = tonumber(mobLevel), tonumber(level)
    if not (m and p) then return 0 end
    local base = 45 + 5 * m
    if m >= p then return math.floor(base * (1 + 0.05 * math.min(m - p, 4))) end
    local gray = p <= 5 and 0 or p <= 39 and (p - math.floor(p / 10) - 5) or p <= 59 and (p - math.floor(p / 5) - 1) or (p - 9)
    if m <= gray then return 0 end
    local zd = p <= 7 and 5 or p <= 9 and 6 or p <= 11 and 7 or p <= 15 and 8 or p <= 19 and 9 or p <= 29 and 11 or p <= 39 and 12
        or p <= 44 and 13 or p <= 49 and 14 or p <= 54 and 15 or p <= 59 and 16 or 17
    return math.max(0, math.floor(base * (1 - (p - m) / zd)))
end

-- the saved state: { style, allZones, skip = { mob = { ["Name|Zone"] = seq }, zone = { [Zone] = seq } }, seq }; a damaged table is reset
function W.GrindStore()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    local g = c.grind
    if type(g) ~= "table" then g = {}; c.grind = g end
    if not validStyle(g.style) then g.style = "gph" end
    if type(g.allZones) ~= "boolean" then g.allZones = false end
    if type(g.skip) ~= "table" then g.skip = {} end
    local seq = tonumber(g.seq) or 0
    for _, k in ipairs({ "mob", "zone" }) do
        local t = type(g.skip[k]) == "table" and g.skip[k] or {}
        g.skip[k] = t
        for key, v in pairs(t) do
            if type(key) ~= "string" then t[key] = nil
            elseif v == true then seq = seq + 1; t[key] = seq -- the spec's plain flag: kept, numbered
            elseif type(v) ~= "number" then t[key] = nil end
        end
    end
    g.seq = seq
    return g
end
-- one key for a mob in a zone, cut the same way here, in the skip list and in the rows
function W.SkipKey(name, zone) return (tostring(name) .. "|" .. tostring(zone)):sub(1, 80) end
function W.GrindSkip(kind, key, on)
    if kind ~= "mob" and kind ~= "zone" then return false end
    key = tostring(key or ""):sub(1, 80)
    if key == "" then return false end
    local g = W.GrindStore()
    local t = g.skip[kind]
    if on == false then t[key] = nil; return true end
    g.seq = g.seq + 1
    t[key] = g.seq
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    while n > W.SKIP_CAP do -- the oldest go first
        local oldK, oldV
        for k, v in pairs(t) do if not oldV or v < oldV then oldK, oldV = k, v end end
        t[oldK] = nil; n = n - 1
    end
    return true
end
function W.GrindSkipCount()
    local g, n = W.GrindStore(), 0
    for _, k in ipairs({ "mob", "zone" }) do for _ in pairs(g.skip[k]) do n = n + 1 end end
    return n
end
-- the skipped ones, newest first: { kind, key, label }
function W.GrindSkipList()
    local g, out = W.GrindStore(), {}
    for _, k in ipairs({ "mob", "zone" }) do
        for key, seq in pairs(g.skip[k]) do
            out[#out + 1] = { kind = k, key = key, seq = seq, label = k == "mob" and (key:gsub("|", ", ")) or (key .. " (zone)") }
        end
    end
    table.sort(out, function(a, b) if a.seq ~= b.seq then return a.seq > b.seq end return a.key < b.key end)
    return out
end

-- the board rows. data = the pack's farm rows, o = { level, zone, style, allZones, window, skip, price(id) -> unit, own = {[mob] = record},
-- isRare(name) }. -> { { name, zone, level, perKill, gph, xp, xph, kills, kt, guess, best (item id), r } } best first
function W.GrindRows(data, o)
    local F = ns.Farms
    o = o or {}
    local lv = tonumber(o.level)
    if not (F and lv) then return {} end
    local win = o.window or W.GRIND.window
    local skip = o.skip or W.GrindStore().skip
    local style = validStyle(o.style) and o.style or "gph"
    local own = o.own or {}
    local price = o.price or function() return nil end
    local pick = {}
    for _, r in ipairs(type(data) == "table" and data or {}) do
        local name, zone = r[2], tostring(r[3] or "")
        if r[1] == "m" and type(name) == "string" and name:sub(1, 1) ~= "#" then
            local ml = F.Level(r)
            local ok = ml >= lv + win[1] and ml <= lv + win[2]
            if ok and not o.allZones and o.zone and zone ~= o.zone then ok = false end
            if ok and (skip.mob[W.SkipKey(name, zone)] or skip.zone[zone]) then ok = false end
            if ok and F.IsHidden("mob", name) then ok = false end
            if ok and o.isRare and o.isRare(name) then ok = false end
            if ok then
                local cur = pick[name]
                -- one row per name: the local one stays, else the closest level
                local better = not cur or (zone == o.zone and cur.zone ~= o.zone)
                    or (cur.zone ~= o.zone and zone ~= o.zone and math.abs(ml - lv) < math.abs(cur.level - lv))
                if better then pick[name] = { r = r, zone = zone, level = ml } end
            end
        end
    end
    local out = {}
    for name, c in pairs(pick) do
        local rec = own[name]
        local kills = rec and tonumber(rec.k) or 0
        local v, guess, bestId, bestV
        if rec and kills >= F.OWN_MIN then
            local _, parts
            v, parts = F.OwnValue(rec, price)
            guess = false
            for _, p in ipairs(parts or {}) do if not bestV or p.value > bestV then bestId, bestV = p.id, p.value end end
        end
        if not v then
            guess = true
            v = F.CoinPerKill(c.level)
            for _, d in ipairs(type(c.r[7]) == "table" and c.r[7] or {}) do
                local x = F.PerKill(d, price(d[1]))
                if x then v = v + x; if not bestV or x > bestV then bestId, bestV = d[1], x end end
            end
        end
        local kt = rec and F.KillTimeOf(rec) or nil
        local kph = kt and 3600 / (kt + F.TRAVEL) or F.KillsPerHour(c.level - lv)
        local xp = W.XPKill(c.level, lv)
        out[#out + 1] = { name = name, zone = c.zone, level = c.level, perKill = v, gph = v * kph, xp = xp, xph = xp * kph, kills = kills, kt = kt,
            guess = guess, best = bestId, r = c.r }
    end
    table.sort(out, function(a, b)
        local x, y
        if style == "gph" then x, y = a.gph, b.gph elseif style == "gpk" then x, y = a.perKill, b.perKill elseif style == "xp" then x, y = a.xph, b.xph end
        if x and x ~= y then return x > y end
        if style == "easy" then
            if a.level ~= b.level then return a.level < b.level end
            if (a.kt or math.huge) ~= (b.kt or math.huge) then return (a.kt or math.huge) < (b.kt or math.huge) end
        elseif style == "new" and a.kills ~= b.kills then return a.kills < b.kills end
        if a.name ~= b.name then return a.name < b.name end
        return a.zone < b.zone
    end)
    return out
end

local function score(r, style) if style == "gph" then return r.gph elseif style == "gpk" then return r.perKill elseif style == "xp" then return r.xph end end
-- the lead line: { text, move, mob }; nil when nothing fits. current = the mob you are farming now (nil: none)
function W.GrindLead(rows, current, style)
    local best = rows and rows[1]
    if not best then return nil end
    local cur
    for _, r in ipairs(rows) do if r.name == current then cur = r; break end end
    local unit = style == "gpk" and "gold a kill" or style == "xp" and "XP an hour" or "gold an hour"
    if current and current ~= best.name then
        local sb, sc = score(best, style), cur and score(cur, style)
        if not cur then
            return { text = string.format("Move on: %s, %s is not on the board", best.name, current), move = true, mob = best.name }
        elseif sb and sc and sc > 0 and sb >= sc * (1 + W.GRIND.move) - 1e-9 then
            return { text = string.format("Move on: %s, %+.0f%% %s", best.name, (sb / sc - 1) * 100, unit), move = true, mob = best.name }
        end
    end
    return { text = "Next: " .. best.name, move = false, mob = best.name }
end

-- the zones whose level band fits when no mob does (the same list as the questing zones), skipped zones left out
function W.GrindZones(level)
    local g = W.GrindStore()
    local out = {}
    for _, z in ipairs(W.WhereToQuest(ns.Zones, level, { faction = faction(), max = 6 }).zones) do
        if not g.skip.zone[z.name] then out[#out + 1] = z end
    end
    return out
end

-- this player's board right now: rows, context. price = W.price() when set (tests), else the Farm page's valuer
function W.GrindNow(o)
    local F = ns.Farms
    o = o or {}
    local d = F and F.Data and F.Data()
    local lv = level()
    if not (d and lv and F) then return {}, nil end
    local g = W.GrindStore()
    local price = W.price and W.price() or F.Valuer({ src = F.Sources(nil) })
    local R = ns.Rares
    local rareNames
    if R and R.Data then
        rareNames = {}
        for _, list in pairs(R.Data() or {}) do for _, x in ipairs(list) do rareNames[tostring(x.n)] = true end end
    end
    local zone = pc(_G.GetRealZoneText) or pc(_G.GetZoneText)
    local c = { level = lv, zone = zone, style = o.style or g.style, allZones = o.allZones == nil and g.allZones or o.allZones, skip = g.skip,
        price = price, own = F.Own(), isRare = rareNames and function(n) return rareNames[n] end or nil }
    return W.GrindRows(d.rows, c), c
end
-- the lead for the farm run panel; current = the mob with most kills this run
function W.GrindLeadNow(current)
    local rows, c = W.GrindNow()
    return c and W.GrindLead(rows, current, c.style) or nil
end

-- click-to-target. The macro line is one /targetexact: names cannot add a line or a colour code
function W.GrindMacro(name) return "/targetexact " .. tostring(name):gsub("[%c|]", " "):sub(1, 60) end
local function inCombat() return _G.InCombatLockdown and _G.InCombatLockdown() and true or false end
W.buttons, W.rowText = {}, {}
-- the secure button for row i: nil in combat (attributes are not touched), else the button set to target `name`; shift-click puts the skull on
-- the target through the secure raidtarget type (one click = one action)
function W.GrindButton(i, name, parent)
    if inCombat() or not _G.CreateFrame then return nil end
    local b = W.buttons[i]
    if not b then
        local ok, f = pcall(_G.CreateFrame, "Button", nil, parent or _G.UIParent, "SecureActionButtonTemplate")
        if not ok or not f then return nil end
        b = f; W.buttons[i] = b
        pcall(b.RegisterForClicks, b, "LeftButtonUp")
    end
    pcall(b.SetAttribute, b, "type1", "macro")
    pcall(b.SetAttribute, b, "macrotext1", W.GrindMacro(name))
    pcall(b.SetAttribute, b, "shift-type1", "raidtarget")
    pcall(b.SetAttribute, b, "shift-marker1", 8)
    return b
end

---------------------------------------------------------------- card models (the page draws them with JournalView's cards)
-- columns for a width: as many as fit at `min` px each, 1 to 3
function W.Cols(width, min) return math.max(1, math.min(3, math.floor((tonumber(width) or 0) / min))) end
-- the plan's dungeons as journal cards (image, LV, quests x/y, wanted badge) + "+40.8 EP expected"; insts = guild data instances
-- (nil without TorporSim_Guild: name and gain only), m = Panels.DropModel, delta = ns.Delta
function W.DungeonCards(p, insts, m, delta)
    local J = ns.Journal
    local out, zone = {}, {}
    for _, z in ipairs(ns.Zones or {}) do zone[z.name] = true end
    for _, e in ipairs(W.Dungeons(p)) do
        local want, inst = J and J.NameKeys(e.name)[1]
        for _, i in ipairs(J and insts or {}) do
            local k = J.NameKeys(i.n)
            if not inst and (k[1] == want or k[2] == want) then inst = i end
        end
        -- 4.20.2: an older plan lists open-world zones as runs (a rare's drop in Tanaris); only instances are cards: with the guild data
        -- one of its instances (J.ALIAS joins "The Temple of Atal'Hakkar" to "Sunken Temple") or a Forever raid (the guild data lists no
        -- raids), without it anything but a questing zone
        local raid = insts and J and J.ForeverRaid and J.ForeverRaid(e.name)
        if (insts and (inst or raid)) or (not insts and not zone[e.name]) then
            local c = { key = inst and inst.n or e.name, name = inst and inst.n or e.name, lv = inst and inst.lv or "", kind = "dungeon", done = 0, total = 0,
                extra = string.format(L["+%.1f EP expected"], e.gain), gain = e.gain, plan = e.name, inst = inst }
            if inst then
                c.done, c.total = J.QuestCount(inst)
                c.complete = c.total > 0 and c.done == c.total
                c.wanted = J.WantedFor(inst, m, delta)
            end
            local JVw = ns.JournalView
            if JVw and JVw.AddLooking then pcall(JVw.AddLooking, c) end -- F052: "3 looking" from the LFG chat
            out[#out + 1] = c
        end
    end
    return out
end
-- questing zones as cards: LV, hub + why as the small line, quest count from the guild data's zq when it has the zone;
-- count(zone) -> done, total (F204 QuestList.Count) makes it "12/40" (this character's quests done there)
function W.ZoneCards(q, zq, count)
    local out = {}
    for _, z in ipairs(q and q.zones or {}) do
        local n = type(zq) == "table" and type(zq[z.name]) == "table" and #zq[z.name] or nil
        local d, t = nil, nil
        if count then d, t = count(z.name) end
        if t then n = string.format("%.0f/%.0f", d, t) end
        out[#out + 1] = { key = z.name, name = z.name, lv = string.format("%d-%d", z.levels[1], z.levels[2]), kind = "zone", quests = n,
            note = (z.hub and (z.hub .. "\n") or "") .. z.why:gsub("; ", " - "), zone = z,
            tip = { z.name, z.hub and string.format(L["Hub: %s"], z.hub) or nil, z.why, #z.nearby > 0 and ("Dungeons nearby: " .. table.concat(z.nearby, ", ")) or nil } }
    end
    return out
end
-- every unowned BoE / world drop of the plan (Drop list model, BoEs first) as item tiles: price = our AH scan, else TSM market
function W.ItemTiles(m, tsm)
    local out = {}
    for _, it in ipairs(m and m.world and m.world.items or {}) do
        if not it.owned then
            local t = { id = it.id, text = it.text, boe = it.boe, price = it.price, priceSrc = it.price and "AH" or nil }
            if not t.price and tsm then local v = tsm(it.id); if v and (v.market or v.minBuyout) then t.price, t.priceSrc = v.market or v.minBuyout, "TSM" end end
            out[#out + 1] = t
        end
    end
    return out
end

-- section order: below 60 questing zones, dungeons, BoEs; at 60 attunements, dungeons, raids (Forever's), BoEs
function W.Order(level)
    if (tonumber(level) or 0) >= MAX_LV then return { "attune", "dungeons", "raids", "boes" } end
    return { "route", "zones", "dungeons", "boes" }
end
-- F042 "Train next": Log.TrainNext's plan -> {head, money, rows (6 at most + "and N more")} | nil (no catalog or nothing soon)
function W.TrainLines(p, coin, level)
    if type(p) ~= "table" or (p.nowN or 0) + (p.nextN or 0) == 0 then return nil end
    local function n(k) return k == 1 and "1 spell" or (k .. " spells") end
    local out = { head = string.format("Train now: %s, %s. Next 2 levels: %s, %s.", n(p.nowN), coin(p.nowCost), n(p.nextN), coin(p.nextCost)),
        money = (p.short or 0) > 0 and ("Short by " .. coin(p.short)) or "You can afford it", rows = {} }
    for i, r in ipairs(p.rows) do
        if i > 6 then out.rows[7] = string.format("and %d more", #p.rows - 6); break end
        out.rows[i] = string.format("Level %d  %s%s  %s", r.level, tostring(r.name), (r.rank and r.rank ~= "") and (" (" .. r.rank .. ")") or "", coin(r.cost))
    end
    return out
end
-- attunement chains (Attune.lua, Forever's) as cards: x/y progress and the next step; all = Attune.All() (nil: unknown)
function W.AttuneCards(chains, forever, all)
    local out = {}
    for _, c in ipairs(chains or {}) do
        local p = forever[c.id] and all and all[c.id]
        if p then
            out[#out + 1] = { key = "attune:" .. c.id, name = c.name, lv = "", kind = "attune", chain = c, progress = p, done = p.done,
                ctaNext = p.done and "Attuned" or string.format("%d/%d", p.step, p.of), note = not p.done and p.nextText and ("Next: " .. p.nextText) or nil,
                artKey = c.name, tip = { c.name .. " attunement", p.done and "Done" or string.format("Step %d of %d", p.step + 1, p.of), p.nextText } }
        end
    end
    table.sort(out, function(a, b) if (a.done and 1 or 0) ~= (b.done and 1 or 0) then return not a.done end return a.name < b.name end)
    return out
end
-- the active plan (Way's route) as checklist lines around the current step: { text, state = "done"|"current"|"next" }
function W.PlanLines(route, around)
    local out = {}
    if not route then return out end
    local from, to = math.max(1, route.i - 2), math.min(#route.pins, route.i + (around or 5))
    for i = from, to do
        local p = route.pins[i]
        out[#out + 1] = { text = string.format("%d. %s  |cff9aa0ad%s|r", i, p.label, p.zone or ""), state = i < route.i and "done" or i == route.i and "current" or "next" }
    end
    return out
end
-- one dungeon / raid's detail in Dungeons & Raids in one click: the journal's filters (search, wanted only, favourites) are cleared
-- first, or JournalView.Open would not find a card they hide and fall back to the overview
function W.OpenInstance(name)
    local GD, JV = ns.GD, ns.JournalView
    if GD and GD.state then
        GD.state.jf = GD.state.jf or {}
        GD.state.jf.q, GD.state.jf.fav = "", nil
        if type(GD.state.jv) == "table" then GD.state.jv.wanted = nil end
    end
    if JV and JV.Open then JV.Open(name) end
end

---------------------------------------------------------------- page: one scroll of sections, cards / tiles in 1-3 columns by width
local V = { pools = {} }

local function open(key) local U = ns.UI; if U and U.Open then U.Open(key) end end
local function pool(kind, make)
    local p = V.pools[kind] or { n = 0, list = {} }
    V.pools[kind] = p
    p.n = p.n + 1
    local o = p.list[p.n] or make()
    p.list[p.n] = o
    o:Show()
    return o
end
-- every pooled object hidden and its text cleared: a recycled note, heading or tile starts blank (F007: recycled cells showed old text)
local function blank(o) if o.SetText and o.GetObjectType and o:GetObjectType() == "FontString" then o:SetText("") end; for _, k in ipairs({ "name", "sub", "val" }) do if type(o[k]) == "table" and o[k].SetText then o[k]:SetText("") end end end
local function reset() for k, p in pairs(V.pools) do for _, o in ipairs(p.list) do o:Hide(); blank(o); if k == "head" then o.line:Hide() end end; p.n = 0 end end

-- the world map at that zone (no hub coordinates in the data yet)
local function showZone(name)
    local id = ns.Way and ns.Way.MapByName and ns.Way.MapByName(name)
    local WM = _G.WorldMapFrame
    if not (id and WM) or (_G.InCombatLockdown and _G.InCombatLockdown()) then return end -- the world map is not opened in combat (as JournalView.ShowOnMap)
    if ns.Map and ns.Map.Open(id) then return end -- F308: our map window unless the player uses Blizzard's
    if ns.Pad and ns.Pad.StandDown("world map") then return end -- F218: opening it from addon code taints the pad bindings in the gamepad style
    pcall(function()
        if not WM:IsShown() then if _G.ToggleWorldMap then _G.ToggleWorldMap() elseif _G.ShowUIPanel then _G.ShowUIPanel(WM) end end
        WM:SetMapID(id)
    end)
end

local function itemTile(parent)
    local T = ns.Theme
    local b = T.Panel(parent, T.C.panel, T.C.border, "Button")
    local hl = T.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    b.icon = T.Icon(b, 36); b.icon:SetPoint("TOPLEFT", 5, -6)
    b.name = T.Text(b, ""); b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 6, 0); b.name:SetPoint("RIGHT", -6, 0); b.name:SetWordWrap(false)
    b.sub = T.Text(b, "", T.C.muted); b.sub:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -2); b.sub:SetPoint("RIGHT", -6, 0); b.sub:SetWordWrap(false)
    b.val = T.Text(b, "", T.C.gold); b.val:SetPoint("TOPLEFT", b.sub, "BOTTOMLEFT", 0, -2); b.val:SetPoint("RIGHT", -6, 0); b.val:SetWordWrap(false)
    b:SetScript("OnEnter", function(self)
        local tt = _G.GameTooltip
        if not (tt and self.id) then return end
        tt:SetOwner(self, "ANCHOR_RIGHT")
        if not (tt.SetItemByID and pcall(tt.SetItemByID, tt, self.id)) then pcall(tt.SetHyperlink, tt, "item:" .. self.id) end
        tt:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    b:SetScript("OnClick", function(self)
        local sh = _G.IsShiftKeyDown
        if not (self.id and sh and sh()) then return end
        local P = ns.Panels
        local link; if P and P.GetItem then link = select(2, P.GetItem(self.id)) end
        pcall(_G.ChatEdit_InsertLink, link or ("item:" .. self.id))
    end)
    return b
end
local function bindTile(b, t)
    local T, P = ns.Theme, ns.Panels
    b.id = t.id
    local name, _, icon, q = P.GetItem(t.id)
    b.icon:SetItem(icon, q)
    b.name:SetText(name or ("item " .. t.id)); T.SetColor(b.name, T.QualityColor(q or 1))
    local w = ns.Wanted and ns.Wanted(t.id)
    local parts = {}
    if w and ns.SlotName then parts[#parts + 1] = ns.SlotName(w.slot) end
    if t.boe then parts[#parts + 1] = "BoE" end
    if t.text then parts[#parts + 1] = t.text end
    b.sub:SetText(table.concat(parts, " \194\183 "))
    local v = {}
    if t.price then v[#v + 1] = (P.Money and P.Money(t.price) or tostring(t.price)) .. " |cff9aa0ad" .. t.priceSrc .. "|r" end
    local g = ns.Delta and ns.Delta(t.id)
    if g and g > 0 then v[#v + 1] = string.format("|cff4cc26a+%.1f EP|r", g) elseif w then v[#v + 1] = string.format("%.1f EP", w.ep) end
    b.val:SetText(table.concat(v, "   "))
end

local function itemIconText(id)
    local ic
    local f = _G.C_Item and _G.C_Item.GetItemIconByID or _G.GetItemIcon
    if type(f) == "function" then local ok, v = pcall(f, id); if ok then ic = v end end
    return ic and string.format("|T%s:14|t ", tostring(ic)) or ""
end
-- Take me there: the mob's spawns marked on the map and the arrow on them (Farms.lua's Mark / Plan)
function W.GrindGo(r)
    local F = ns.Farms
    if not (F and r and r.r) then return 0 end
    F.Mark(r.r)
    return F.Plan(r.r)
end

local function section(y, text)
    local T = ns.Theme
    local h = pool("head", function() return T.Section(V.child, "", 0, 0) end)
    h:SetText(text); h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, -y); h.line:Show()
    return y + 22
end
local function note(y, text)
    local T = ns.Theme
    local fs = pool("note", function() local f = T.Text(V.child, "", T.C.muted); f:SetJustifyH("LEFT"); return f end)
    fs:SetText(text); fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 8, -y); fs:SetPoint("RIGHT", V.child, "RIGHT", -8, 0)
    T.SetColor(fs, T.C.muted) -- a note recycled from the plan checklist kept its white
    return y + 18
end
local function grid(y, list, W0, minW, h, make, bind)
    local cols = W.Cols(W0, minW)
    local cw = math.floor((W0 - (cols - 1) * 6) / cols)
    for i, d in ipairs(list) do
        local o = make()
        o:ClearAllPoints(); o:SetSize(cw, h)
        o:SetPoint("TOPLEFT", ((i - 1) % cols) * (cw + 6), -(y + math.floor((i - 1) / cols) * (h + 6)))
        local JV = ns.JournalView
        if JV and JV.Try then JV.Try("Where card", bind, o, d) else bind(o, d) end -- one bad card is logged, the rest still draw
    end
    return y + math.ceil(#list / cols) * (h + 6) + 6
end

-- the shared journal card plus an "Add to plan" button (bound per card: d.addPlan)
function W.NewPlanCard(parent)
    local T = ns.Theme
    local c = ns.JournalView.NewCard(parent)
    c.addBtn = T.Button(c, "+ Plan", 48, function(self) if self.fn then self.fn() end end, false, 16)
    c.addBtn:SetPoint("BOTTOMRIGHT", -4, 24)
    c.addBtn:SetFrameLevel((tonumber(c:GetFrameLevel()) or 1) + 5)
    return c
end
local function planCard() return pool("card", function() return W.NewPlanCard(V.child) end) end
function W.BindPlanCard(o, d)
    ns.JournalView.BindCard(o, d)
    if o.addBtn then
        o.addBtn.fn = d.addPlan; o.addBtn:SetShown(d.addPlan and true or false)
        o.addBtn.tip = d.planTip or "Add to plan: the steps go on the map and the arrow walks you through them"
    end
end

local function side() local f = faction(); return f == "Horde" and "H" or "A" end
local function checklist(y)
    local T, Wy = ns.Theme, ns.Way
    local r = Wy and Wy.route
    if not r then return y end
    y = section(y, string.format(L["Your plan: %s"], r.title or L["route"]) .. string.format("  (%d/%d)", math.min(r.i, #r.pins), #r.pins))
    for _, l in ipairs(W.PlanLines(r)) do
        local mark = l.state == "done" and "|cff4cc26a+|r " or l.state == "current" and "|cfff0b938>|r " or "   "
        local fs = pool("note", function() local f = T.Text(V.child, "", T.C.muted); f:SetJustifyH("LEFT"); return f end)
        fs:SetText(mark .. l.text); fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 8, -y); fs:SetPoint("RIGHT", V.child, "RIGHT", -8, 0)
        T.SetColor(fs, l.state == "current" and T.C.white or T.C.muted)
        y = y + 16
    end
    local b1 = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
    b1:SetText(L["Next step"]); b1.fn = function() Wy.RouteNext(); W.Refresh() end
    b1:ClearAllPoints(); b1:SetPoint("TOPLEFT", 8, -y - 2)
    local b2 = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
    b2:SetText(L["Clear plan"]); b2.fn = function() Wy.RouteClear(); W.Refresh() end
    b2:ClearAllPoints(); b2:SetPoint("LEFT", b1, "RIGHT", 6, 0)
    return y + 28
end

function W.Refresh()
    if not V.pane then return end
    if inCombat() and (V.grind or next(W.buttons)) then W.dirty = true; return end -- the secure row buttons are not moved, shown or hidden in combat; PLAYER_REGEN_ENABLED redraws
    W.dirty = nil
    local GD, JV, P, Wy, J = ns.GD, ns.JournalView, ns.Panels, ns.Way, ns.Journal
    if not JV then return end -- the cards live in JournalView.lua (TOC: loaded after this file, always there in the game)
    reset()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local d = GD and GD.Installed and GD.Installed() and GD.Data() or nil
    local m = P and P.DropModel and P.DropEnv and P.DropModel(p, P.DropEnv()) or nil
    local W0 = math.max(240, JV.Width(V.sf, 548))
    V.child:SetWidth(W0)
    local CH = math.max(84, math.min(100, math.floor(W0 / W.Cols(W0, 250) * 0.34)))
    local lv = level()
    local y = checklist(0)
    local Lg = ns.Log
    local TV = ns.TrainerView
    local inWindow = TV and TV.Replaces and TV.Replaces() -- F311: the plan shows inside the trainer window; no copy here (Settings > Trainer switches back)
    local tl = not inWindow and Lg and Lg.TrainNext and W.TrainLines(Lg.TrainNext(lv, tonumber((select(2, pcall(_G.GetMoney or function() return 0 end))))),
        function(c) return P and P.Money and P.Money(c) or tostring(c) end, lv)
    if tl then -- F042: what the class trainer has for you now and in the next two levels (the account catalog fills from every visit)
        y = section(y + 4, L["Train next"])
        y = note(y, tl.head)
        y = note(y, tl.money)
        for _, r in ipairs(tl.rows) do y = note(y, "   " .. r) end
    end
    if inWindow then
        y = section(y + 4, L["Train next"])
        y = note(y, L["Your train plan shows inside the trainer window (Settings > Trainer switches it back here)."])
    end
    local Tr = ns.DownRank
    local stale = Tr and Tr.Stale and Tr.Stale() or {}
    if #stale > 0 then -- F043: bar slots on an older rank; rewritten only by the click below (out of combat), right-click a row keeps it low
        y = section(y + 4, L["Old ranks on your bars"])
        y = note(y, Tr.Line() or L["All old ranks are kept low"])
        local T = ns.Theme
        for i, r in ipairs(stale) do
            if i > 8 then y = note(y, string.format("and %.0f more", #stale - 8)); break end
            local b = pool("oldrank", function()
                local x = T.Button(V.child, "", 200, function(self, mouse) if mouse == "RightButton" and self.slot then Tr.KeepLow(self.slot, not Tr.IsKept(self.slot)); W.Refresh() end end, false, 18)
                if x.RegisterForClicks then x:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
                return x
            end)
            b.slot, b.tip = r.slot, Tr.Tip(r)
            b:SetText(Tr.RowText(r)); b:SetWidth(math.max(120, W0 - 16))
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", 8, -y)
            y = y + 20
        end
        local ub = pool("btn", function() return T.Button(V.child, "", 160, function(self) if self.fn then self.fn() end end, false, 18) end)
        ub:SetText(L["Update bars"]); ub.tip = "Puts the best known rank on each slot above (macros and items are not touched). Out of combat only."
        ub.fn = function() if Tr.Update then Tr.Update(); W.Refresh() end end
        ub:ClearAllPoints(); ub:SetPoint("TOPLEFT", 8, -y - 2)
        y = y + 26
    end
    local parts = {}
    function parts.dungeons()
        y = section(y + 4, L["Dungeons for your plan"])
        local dc = W.DungeonCards(p, d and GD.Instances(d, GD.Faction()) or nil, m, ns.Delta)
        for _, c in ipairs(dc) do
            c.onClick = function() W.OpenInstance(c.plan) end
            if c.inst and Wy then c.addPlan = function() Wy.PlanStart(c.name .. " quests", Wy.PlanDungeon(c.inst)) end; c.planTip = "Add to plan: every quest of " .. c.name .. " still to do, then the entrance and the turn-ins" end
        end
        if #dc == 0 then y = note(y, L["Import a plan from wowsim.torpor.dk to rank the dungeons for your gear."])
        else y = grid(y, dc, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.route() -- 4.20: the next steps of the levelling route (TorporSim_Guild), the hub and why; Arrow puts them on the map
        local lr = d and d.lroute
        if not lr then return end
        local okR, _, race = pcall(_G.UnitRace, "player")
        local okC, _, class = pcall(_G.UnitClass, "player")
        race, class = okR and race or nil, okC and class or nil
        local card = W.LevelRoute(lr, lv, race, class, function(q) return J and J.QuestStatus and J.QuestStatus(q) or "todo" end, 3)
        if not card then return end
        y = section(y + 4, string.format(L["Next on your route: %s"], card.route.n))
        y = note(y, card.hub)
        y = note(y, card.why)
        local T = ns.Theme
        for i, e in ipairs(card.steps) do
            local qn = e.q and ns.QuestGraph and ns.QuestGraph.Name(e.q)
            local fs = pool("note", function() local f = T.Text(V.child, "", T.C.muted); f:SetJustifyH("LEFT"); return f end)
            fs:SetText((i == 1 and "|cfff0b938>|r " or "   ") .. e.t .. (qn and not e.t:find(qn, 1, true) and ("  |cff9aa0ad- quest: " .. qn .. "|r") or ""))
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 8, -y); fs:SetPoint("RIGHT", V.child, "RIGHT", -8, 0)
            T.SetColor(fs, i == 1 and T.C.white or T.C.muted)
            y = y + 16
        end
        if #card.steps == 0 then y = note(y, L["This part of the route is done."]) end
        local b = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
        b:SetText(L["Arrow"]); b:ClearAllPoints(); b:SetPoint("TOPLEFT", 8, -y - 2)
        b.tip = "Put these steps on the map and the arrow (quest givers from the guild's quest data)"
        b.fn = function() if Wy then Wy.PlanStart(card.route.n, W.RoutePins(card, d.qg)) end end
        y = y + 26
        y = note(y, string.format("%d of %d steps left. Route: %s", card.left, card.total, card.credit))
    end
    function parts.zones()
        local q = W.Now()
        y = section(y + 4, lv and string.format(L["Questing zones for level %d"], lv) or L["Questing zones"])
        local QL = ns.QuestList
        local zc = W.ZoneCards(q, d and d.zq, QL and QL.Count)
        for _, c in ipairs(zc) do
            c.tiles = J and Wy and Wy.MapByName and J.MapTiles(Wy.MapByName(c.name)) or nil
            c.artKey = c.zone and c.zone.continent or nil -- no map art: the continent's loading screen
            c.onClick = function() showZone(c.name) end
            c.tip[#c.tip + 1] = "Click: open the world map at this zone"
            if QL and type(c.quests) == "string" then c.tip[#c.tip + 1] = "Quests done here: " .. c.quests .. " (all of them: Levelling > Quests)" end
            if Wy then c.addPlan = function() Wy.PlanStart("Travel to " .. c.name, Wy.PlanZone(c.name, c.zone.hub)) end; c.planTip = "Add to plan: the way there (boat or zeppelin when it is on the other continent), then the hub" end
        end
        if #zc == 0 then y = note(y, L["No zone data for your level."])
        else y = grid(y, zc, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.attune()
        local A = ns.Attune
        y = section(y + 4, L["Attunements"])
        local ac = A and W.AttuneCards(A.CHAINS, A.FOREVER, A.All()) or {}
        for _, c in ipairs(ac) do
            c.onClick = function() open("attune") end
            if Wy and not c.done then c.addPlan = function() Wy.PlanStart(c.name .. " attunement", Wy.PlanAttune(c.chain, c.progress, side())) end; c.planTip = "Add to plan: the attunement's remaining steps" end
        end
        if #ac == 0 then y = note(y, L["The client cannot tell your attunement quests yet."])
        else y = grid(y, ac, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.raids()
        y = section(y + 4, L["Raids"])
        local rc = d and J and J.Cards(GD.Instances(d, GD.Faction()), "raid", { model = m, delta = ns.Delta, raidsExtra = d.ri, raidFacts = d.raids }) or {}
        for _, c in ipairs(rc) do
            if JV.ResetShort then c.extra = JV.ResetShort(c.name) end
            c.onClick = function() W.OpenInstance(c.name) end
            if Wy and c.inst then c.addPlan = function() Wy.PlanStart(c.name, Wy.PlanDungeon(c.inst)) end; c.planTip = "Add to plan: the way to the entrance (and its quests)" end
        end
        if #rc == 0 then y = note(y, L["Install TorporSim_Guild for the raid cards."])
        else y = grid(y, rc, W0, 250, CH, planCard, W.BindPlanCard) end
    end
    function parts.boes()
        y = section(y + 4, L["BoEs and world drops"])
        local M = ns.Market
        local tiles = W.ItemTiles(m, M and M.TSM and function(id) local ok, v = pcall(M.TSM, id); return ok and v or nil end)
        if #tiles == 0 then y = note(y, L["Nothing from world drops on your list."])
        else y = grid(y, tiles, W0, 180, 52, function() return pool("tile", function() return itemTile(V.child) end) end, bindTile) end
    end
    function parts.grind() -- F395: near-level mobs by style, the move-on lead, the skip list, click-to-target
        local T, F = ns.Theme, ns.Farms
        y = section(y + 4, L["Grind: mobs near your level"])
        local function chip(x, text, on, fn, tip)
            local b = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
            b:SetText(on and ("|cffF0B938" .. text .. "|r") or text); b.fn = fn; b.tip = tip
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -y)
            return x + 94
        end
        local g = W.GrindStore()
        local x = 8
        for _, st in ipairs(W.STYLES) do
            x = chip(x, L[st[2]], g.style == st[1] and not V.skipped, function() g.style = st[1]; V.skipped = nil; W.Refresh() end,
                L["Rank the mobs by this style"])
        end
        y = y + 22
        x = 8
        x = chip(x, L["All zones"], g.allZones, function() g.allZones = not g.allZones; W.Refresh() end, L["Add near-level mobs of every zone (your zone's same-named mob stays)"])
        x = chip(x, string.format(L["Skipped (%.0f)"], W.GrindSkipCount()), V.skipped, function() V.skipped = not V.skipped or nil; W.Refresh() end,
            L["The mobs and zones you skipped, with Restore"])
        y = y + 24
        if V.skipped then
            local list = W.GrindSkipList()
            if #list == 0 then y = note(y, L["Nothing skipped."]) end
            for _, e in ipairs(list) do
                y = note(y, e.label)
                local b = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
                b:SetText(L["Restore"]); b.fn = function() W.GrindSkip(e.kind, e.key, false); W.Refresh() end; b.tip = nil
                b:ClearAllPoints(); b:SetPoint("TOPRIGHT", V.child, "TOPRIGHT", -8, -(y - 20))
            end
            return
        end
        local rows = W.GrindNow()
        local lead = W.GrindLead(rows, nil, g.style)
        if not F or not F.Data() then y = note(y, L["Install TorporSim_Guild for the mob list."]); return end
        if lead then y = note(y, lead.text) end
        local zone = pc(_G.GetRealZoneText) or ""
        if #rows == 0 then
            y = note(y, string.format(L["No mob fits level %.0f here. Zones that do:"], lv or 0))
            for _, z in ipairs(W.GrindZones(lv)) do
                y = note(y, string.format("%s  L%.0f-%.0f", z.name, z.levels[1], z.levels[2]))
                local b = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
                b:SetText(L["Take me there"]); b.fn = function() if Wy then Wy.PlanStart("Travel to " .. z.name, Wy.PlanZone(z.name, z.hub)) end end
                b:ClearAllPoints(); b:SetPoint("TOPRIGHT", V.child, "TOPRIGHT", -100, -(y - 20))
                local sb = pool("btn", function() return T.Button(V.child, "", 90, function(self) if self.fn then self.fn() end end, false, 18) end)
                sb:SetText(L["Skip zone"]); sb.fn = function() W.GrindSkip("zone", z.name, true); W.Refresh() end
                sb:ClearAllPoints(); sb:SetPoint("TOPRIGHT", V.child, "TOPRIGHT", -8, -(y - 20))
            end
            return
        end
        local shown = {}
        for i, r in ipairs(rows) do
            if i > 12 then break end
            local sec = W.GrindButton(i, r.name, V.child)
            local icon = r.best and itemIconText(r.best) or ""
            local text = string.format("%s%s  L%.0f  %s%s/kill  %s%s/h  %.0f/%.0f", icon, F.MobLabel(r.name), r.level, r.guess and "~" or "", F.Gold(r.perKill),
                r.guess and "~" or "", F.Gold(r.gph), math.min(r.kills, F.OWN_MIN), F.OWN_MIN)
            if sec then
                local fs = W.rowText[i]
                if not fs then fs = T.Text(sec, "", T.C.text); fs:SetPoint("LEFT", 4, 0); fs:SetPoint("RIGHT", -150, 0); fs:SetJustifyH("LEFT"); fs:SetWordWrap(false); W.rowText[i] = fs end
                sec:SetSize(math.max(100, W0 - 8), 20); sec:ClearAllPoints(); sec:SetPoint("TOPLEFT", V.child, "TOPLEFT", 4, -y)
                fs:SetText(text); sec:Show()
                shown[i] = true
            else note(y, text) end
            local go = pool("btn", function() return T.Button(V.child, "", 64, function(self) if self.fn then self.fn() end end, false, 18) end)
            go:SetText(L["Go"]); go.fn = function() W.GrindGo(r) end; go.tip = L["Mark its spawns on the map and point the arrow at them"]
            go:ClearAllPoints(); go:SetPoint("TOPRIGHT", V.child, "TOPRIGHT", -76, -y - 1)
            go:SetFrameLevel((tonumber(go.GetFrameLevel and go:GetFrameLevel()) or 1) + 6)
            local sk = pool("btn", function() return T.Button(V.child, "", 64, function(self) if self.fn then self.fn() end end, false, 18) end)
            sk:SetText(L["Skip"]); sk.fn = function() W.GrindSkip("mob", W.SkipKey(r.name, r.zone), true); W.Refresh() end; sk.tip = L["Leave this mob out (Skipped lists it, Restore brings it back)"]
            sk:ClearAllPoints(); sk:SetPoint("TOPRIGHT", V.child, "TOPRIGHT", -8, -y - 1)
            sk:SetFrameLevel((tonumber(sk.GetFrameLevel and sk:GetFrameLevel()) or 1) + 6)
            y = y + 22
        end
        for i, b in pairs(W.buttons) do if not shown[i] then b:Hide() end end -- out of combat only (Refresh returned early otherwise)
        y = note(y, L["Click a mob to target it. Shift-click marks your current target. ~ is a guess from the site's numbers until you have 20 kills."])
    end
    for _, b in pairs(W.buttons) do pcall(b.Hide, b) end -- out of combat only (above): no stale clickable row survives an early return
    if V.grind then parts.grind() end
    for _, k in ipairs(W.Order(lv)) do parts[k]() end
    V.child:SetHeight(math.max(1, y))
end
W.Refresh = ns.Theme.Serial(W.Refresh) -- a resize mid-render reruns it after, never inside (doubled cards, 2026-12-09)

-- the Grind chip's state (the page and the tests)
function W.SetGrind(on) V.grind = on and true or nil end

local function build(pane)
    local T = ns.Theme
    V.pane = pane
    local open1 = T.Button(pane, L["Drop list"], 80, function() open("liste") end); open1:SetPoint("TOPRIGHT", -22, 2)
    open1.tip = L["Quest, vendor and crafted items of your plan, Share wishes, Copy as text"]
    open1:SetFrameLevel((tonumber(pane.GetFrameLevel and pane:GetFrameLevel()) or 1) + 10)
    local gb = T.Button(pane, L["Grind"], 70, function(self) V.grind = not V.grind or nil; self:SetText(V.grind and ("|cffF0B938" .. L["Grind"] .. "|r") or L["Grind"]); W.Refresh() end)
    gb:SetPoint("RIGHT", open1, "LEFT", -6, 0)
    gb.tip = L["Grind: mobs near your level ranked by gold an hour, gold a kill, XP speed, easy or new; click one to target it"]
    gb:SetFrameLevel((tonumber(pane.GetFrameLevel and pane:GetFrameLevel()) or 1) + 10)
    local ok, sf = pcall(_G.CreateFrame, "ScrollFrame", nil, pane, "UIPanelScrollFrameTemplate")
    if not ok then sf = _G.CreateFrame("ScrollFrame", nil, pane) end
    sf:SetPoint("TOPLEFT", 0, 0); sf:SetPoint("BOTTOMRIGHT", -22, 0)
    V.child = _G.CreateFrame("Frame", nil, sf); V.child:SetSize(540, 1)
    sf:SetScrollChild(V.child)
    V.sf = sf
    if pane.HookScript then
        pane:HookScript("OnSizeChanged", function() if pane:IsShown() then W.Refresh() end end)
        pane:HookScript("OnShow", function() local C = _G.C_Timer; if C and C.After then C.After(0, W.Refresh) end end) -- real width after the first layout
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LEVEL_UP")
    f:RegisterEvent("PLAYER_REGEN_ENABLED")
    f:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    f:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("Where.OnEvent", function(_, ev, newLevel)
        if ev == "PLAYER_REGEN_ENABLED" or ev == "ZONE_CHANGED_NEW_AREA" then if W.dirty or (V.grind and ev == "ZONE_CHANGED_NEW_AREA") then W.Refresh() end return end
        W.newLevel = tonumber(newLevel)
        if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
    end))
end
local U = ns.UI
if U and U.AddTab then U.AddTab("where", L["Where next"], build, W.Refresh) end
