-- TorporSim: guild map positions. Opt-in (consent key "position"): my position goes to guildmates over Comm kind "P", theirs come back
-- and are drawn on the world map (WorldMapFrame, and OpenMap's stitched map when OpenMapAPI is there). A syncer client keeps
-- TorporSimDB.guildPos for TorporSync to upload to the site.
-- Body "1;<unix ts>;<m|w>;<uiMapID or instanceID>;<x>;<y>;<zone <= 40>": m = map mode x,y 0-10000; w = world mode (inside dungeons),
-- UnitPosition yards*2 (first return first, like Trail.lua). Source priority: addon (their own TorporSim) > group > roster (zone only).
-- F080 death pins (Comm "K", consent "deathpins") live further down. Comm.Pump holds every frame while I am in an instance, so a dungeon position leaves only after I step out (receivers then drop it as old).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.Positions = P

P.MAX_ZONE, P.TTL, P.FUTURE, P.DB_TTL = 40, 300, 300, 86400
P.MIN_GAP, P.EVERY, P.HEARTBEAT = 15, 30, 120
P.MOVE_MAP, P.MOVE_WORLD = 100, 20       -- 1% of the map / 10 yards (in 0.5 yard steps)
P.PRIO = { roster = 1, group = 2, addon = 3 }
P.pos = {}                                -- key -> { who, t, src, mode, m, x, y, zone, lv, class }
P.show = true
P.DOT, P.ME = "Interface\\AddOns\\TorporSim\\Media\\map_guildmate.tga", "Interface\\AddOns\\TorporSim\\Media\\map_me.tga"

local function wall() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3], r[4], r[5] end end
-- one name form, "First Surname" (ns.FullName in Export.lua): the site's character key. Cutting at the "-" (as before) gave "Maltahl"
-- for UnitName("player") ("Maltahl", "Furyvein"), which the site never matched, and a second entry for the roster's "Maltahl Furyvein".
local function full(n) return (ns.FullName and ns.FullName(n)) or tostring(n or "") end
local function key(n) return full(n):lower() end
local function unitName(unit) return ns.UnitFullName and ns.UnitFullName(unit) or pc(_G.UnitName, unit) end
local function clean(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[|;%z\1-\31\127]", ""):gsub("[\128-\255]", "?")) end

---------------------------------------------------------------- mine
local function zoneName() return tostring(pc(_G.GetRealZoneText) or pc(_G.GetZoneText) or ""):gsub("[|;%z\1-\31\127]", ""):sub(1, P.MAX_ZONE) end

-- the instance id while inside a dungeon/raid/battleground (GetInstanceInfo's 8th return), else nil
local function instanceID()
    local inside, ty = pc(_G.IsInInstance)
    if not inside or ty == "none" then return nil end
    local ok, _, _, _, _, _, _, _, id = pcall(_G.GetInstanceInfo or error)
    return ok and type(id) == "number" and id or -1
end

-- -> mode, map, x, y | nil. Inside an instance (F160) a zone/continent map is never used: the client can project the dungeon onto its
-- parent zone (Trail.lua saw the replay jump across the world). Only a dungeon floor map (mapType >= 4) or the instance's own yards.
function P.Read()
    local C = _G.C_Map
    local iid = instanceID()
    local map = C and pc(C.GetBestMapForUnit, "player")
    if iid and type(map) == "number" then
        local info = pc(C.GetMapInfo, map)
        if not (type(info) == "table" and type(info.mapType) == "number" and info.mapType >= 4) then map = nil end
    end
    if type(map) == "number" and type(C.GetPlayerMapPosition) == "function" then
        local pos = pc(C.GetPlayerMapPosition, map, "player")
        if type(pos) == "table" and type(pos.GetXY) == "function" then
            local ok, x, y = pcall(pos.GetXY, pos)
            if ok and type(x) == "number" and type(y) == "number" and not (x == 0 and y == 0) then
                return "m", map, math.max(0, math.min(10000, math.floor(x * 10000 + 0.5))), math.max(0, math.min(10000, math.floor(y * 10000 + 0.5)))
            end
        end
    end
    local ok, x, y, _, id = pcall(_G.UnitPosition or error, "player")
    if ok and type(x) == "number" and type(y) == "number" and type(id) == "number" and (not iid or iid == -1 or id == iid) then
        return "w", id, math.floor(x * 2 + 0.5), math.floor(y * 2 + 0.5)
    end
end

function P.Encode(mode, map, x, y, zone, ts)
    if (mode ~= "m" and mode ~= "w") or type(map) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return nil end
    if mode == "m" and (x < 0 or x > 10000 or y < 0 or y > 10000) then return nil end
    return string.format("1;%d;%s;%d;%d;%d;%s", ts or wall(), mode, map, x, y, (clean(zone):sub(1, P.MAX_ZONE)))
end

-- -> { t, mode, m, x, y, zone } | nil, reason. Strict: any deviation drops the position.
function P.Parse(body, now, ttl)
    if type(body) ~= "string" or #body > 100 then return nil, "size" end
    local ts, mode, m, x, y, zone = body:match("^1;(%d+);([mw]);(%d+);(%-?%d+);(%-?%d+);(.*)$")
    if not ts or #ts > 11 or #m > 6 or #x > 7 or #y > 7 then return nil, "format" end
    ts, m, x, y, now = tonumber(ts), tonumber(m), tonumber(x), tonumber(y), now or wall()
    if #zone > P.MAX_ZONE or zone:find("[%z\1-\31\127|;]") then return nil, "zone" end
    if mode == "m" and (x < 0 or x > 10000 or y < 0 or y > 10000) then return nil, "range" end
    if mode == "w" and (math.abs(x) > 2000000 or math.abs(y) > 2000000) then return nil, "range" end
    if ts > now + P.FUTURE then return nil, "future" end
    if now - ts > (ttl or P.TTL) then return nil, "old" end
    return { t = ts, mode = mode, m = m, x = x, y = y, zone = zone }
end

---------------------------------------------------------------- store
local function persist(e)
    pcall(function()
        if not (ns.Comm and ns.Comm.SyncerFlag and ns.Comm.SyncerFlag()) then return end
        if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
        local db = _G.TorporSimDB.guildPos
        if type(db) ~= "table" then db = {}; _G.TorporSimDB.guildPos = db end
        local now = wall()
        for k, v in pairs(db) do if type(v) ~= "table" or now - (tonumber(v.t) or 0) > P.DB_TTL then db[k] = nil end end
        db[e.who] = { t = e.t, src = e.src, mode = e.mode, m = e.m, x = e.x, y = e.y, zone = e.zone, lv = e.lv, class = e.class }
    end)
end

-- latest wins within a source; a better source always wins; a worse one only once the better is stale
function P.Store(who, e)
    local k = key(who)
    if k == "" then return false end
    e.who = full(who)
    local old, now = P.pos[k], wall()
    if old then
        local fresh = now - old.t <= P.TTL
        if fresh and P.PRIO[old.src] > P.PRIO[e.src] then return false end
        if old.src == e.src and e.t < old.t then return false end
        e.lv, e.class = e.lv or old.lv, e.class or old.class
    end
    P.pos[k] = e
    persist(e)
    P.Refresh()
    return true
end

function P.OnPos(sender, body)
    local e, why = P.Parse(body)
    if not e then return false, why end
    e.src = "addon"
    local k = key(sender)
    local old = P.pos[k]
    if old and old.t == e.t and old.src == "addon" then return false, "dup" end
    return P.Store(sender, e)
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.P = 1 end
if ns.Comm then ns.Comm.Register("P", P.OnPos, "position") end

---------------------------------------------------------------- sending (every EVERY s, at least MIN_GAP apart, only when moved or HEARTBEAT passed)
local last                                -- { t (clock), mode, m, x, y }
local function moved(a, mode, m, x, y)
    if not a or a.mode ~= mode or a.m ~= m then return true end
    return math.max(math.abs(a.x - x), math.abs(a.y - y)) >= (mode == "m" and P.MOVE_MAP or P.MOVE_WORLD)
end
function P.Tick(clock)
    clock = clock or (ns.Comm and ns.Comm.Now() or 0)
    if not (ns.Consent and ns.Consent.Get("position") and ns.Comm) then return false, "consent" end
    if ns.Layer then pcall(ns.Layer.Beacon) end -- F051: this loop is the layer beacon's heartbeat
    if last and clock - last.t < P.MIN_GAP then return false, "gap" end
    local mode, m, x, y = P.Read()
    if not mode then return false, "no position" end
    if last and not moved(last, mode, m, x, y) and clock - last.t < P.HEARTBEAT then return false, "still" end
    local zone = zoneName()
    local body = P.Encode(mode, m, x, y, zone)
    if not body then return false, "body" end
    local mid, why = ns.Comm.Send("P", body)
    if not mid then return false, why end
    last = { t = clock, mode = mode, m = m, x = x, y = y }
    local me = unitName("player")
    if me then
        local lv, cls = pc(_G.UnitLevel, "player"), select(2, pc(_G.UnitClass, "player"))
        P.Store(me, { t = wall(), src = "addon", mode = mode, m = m, x = x, y = y, zone = zone, lv = tonumber(lv), class = type(cls) == "string" and cls or nil })
    end
    return true
end
function P.ResetSend() last = nil end

---------------------------------------------------------------- detected: roster (zone only) and group
function P.ScanRoster()
    local num, info = _G.GetNumGuildMembers, _G.GetGuildRosterInfo
    local n = pc(num)
    if type(info) ~= "function" or type(n) ~= "number" then return 0 end
    local me, cnt = key(unitName("player")), 0
    for i = 1, math.min(n, 1000) do
        local ok, name, _, _, lv, _, zone, _, _, online, _, cls = pcall(info, i)
        if ok and type(name) == "string" and online and key(name) ~= me and type(zone) == "string" and zone ~= "" then
            if P.Store(name, { t = wall(), src = "roster", zone = clean(zone):sub(1, P.MAX_ZONE), lv = tonumber(lv), class = type(cls) == "string" and cls or nil }) then cnt = cnt + 1 end
        end
    end
    return cnt
end

function P.ScanGroup()
    local C = _G.C_Map
    if not C or type(C.GetPlayerMapPosition) ~= "function" then return 0 end
    local raid = pc(_G.IsInRaid)
    local n = tonumber(pc(_G.GetNumGroupMembers)) or 0
    if n <= 1 then return 0 end
    local map = pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return 0 end
    local info = pc(C.GetMapInfo, map)
    local zone = type(info) == "table" and type(info.name) == "string" and clean(info.name):sub(1, P.MAX_ZONE) or ""
    local cnt = 0
    for i = 1, (raid and math.min(n, 40) or math.min(n - 1, 4)) do
        local unit = (raid and "raid" or "party") .. i
        local name = unitName(unit)
        if type(name) == "string" and ns.Comm and ns.Comm.InGuild(name) then
            local pos = pc(C.GetPlayerMapPosition, map, unit)
            local ok, x, y = false
            if type(pos) == "table" and type(pos.GetXY) == "function" then ok, x, y = pcall(pos.GetXY, pos) end
            if ok and type(x) == "number" and type(y) == "number" and not (x == 0 and y == 0) then
                local cls = select(2, pc(_G.UnitClass, unit))
                if P.Store(name, { t = wall(), src = "group", mode = "m", m = map, zone = zone, lv = tonumber(pc(_G.UnitLevel, unit)),
                    class = type(cls) == "string" and cls or nil, x = math.floor(x * 10000 + 0.5), y = math.floor(y * 10000 + 0.5) }) then cnt = cnt + 1 end
            end
        end
    end
    return cnt
end

---------------------------------------------------------------- what to draw
local function colour(cls)
    local t = _G.RAID_CLASS_COLORS and cls and _G.RAID_CLASS_COLORS[cls]
    if type(t) == "table" and t.r then return t.r, t.g, t.b end
    return 0.94, 0.72, 0.22
end

-- vec -> x, y
local function xy(v) if type(v) == "table" and type(v.GetXY) == "function" then local ok, a, b = pcall(v.GetXY, v); if ok then return a, b end end end
local function vec(x, y) return _G.CreateVector2D and pc(_G.CreateVector2D, x, y) end

-- Dungeon map world bounds, learned on the client (the site has no such data): TorporSimDB.mapBounds[uiMapID] = { inst, xMin, xMax, yMin, yMax,
-- x0, y0, x1, y1 } in UnitPosition yards (first return = x); x0,y0 is the map's (0,0) corner, x1,y1 its (1,1) corner. Account-wide.
local function learn(map)
    local C = _G.C_Map
    if type(map) ~= "number" or not C or not _G.CreateVector2D then return false end
    local i0, a = pc(C.GetWorldPosFromMapPos, map, vec(0, 0))
    local i1, b = pc(C.GetWorldPosFromMapPos, map, vec(1, 1))
    local x0, y0 = xy(a); local x1, y1 = xy(b)
    if type(i0) ~= "number" or i0 ~= i1 or not (x0 and y0 and x1 and y1) or (x0 == x1) or (y0 == y1) then return false end
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local db = _G.TorporSimDB
    if type(db.mapBounds) ~= "table" then db.mapBounds = {} end
    db.mapBounds[map] = { inst = i0, xMin = math.min(x0, x1), xMax = math.max(x0, x1), yMin = math.min(y0, y1), yMax = math.max(y0, y1),
        x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
    return true
end
function P.LearnBounds()
    local C = _G.C_Map
    local map = C and pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return 0 end
    local n = learn(map) and 1 or 0
    local g = type(C.GetMapGroupID) == "function" and pc(C.GetMapGroupID, map)
    local mem = g and type(C.GetMapGroupMembersInfo) == "function" and pc(C.GetMapGroupMembersInfo, g)
    for i, f in ipairs(type(mem) == "table" and mem or {}) do
        if i > 20 then break end
        if type(f) == "table" and f.mapID ~= map and learn(f.mapID) then n = n + 1 end
    end
    return n
end

-- Where e sits on the shown map (0..1) or nil. World-mode (dungeon) points convert to the shown map when it is that dungeon's map.
function P.Place(e, shown)
    if e.x == nil then return nil end
    if e.mode == "m" then
        if e.m == shown then return e.x / 10000, e.y / 10000 end
    elseif e.mode == "w" and _G.C_Map then
        local v = vec(e.x / 2, e.y / 2)
        local x, y = xy(v and type(_G.C_Map.GetMapPosFromWorldPos) == "function" and pc(_G.C_Map.GetMapPosFromWorldPos, e.m, v, shown))
        if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 and not (x == 0 and y == 0) then return x, y end
        local b = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.mapBounds) == "table" and _G.TorporSimDB.mapBounds[shown]
        if not x and b and b.inst == e.m then -- learned bounds
            x, y = (e.x / 2 - b.x0) / (b.x1 - b.x0), (e.y / 2 - b.y0) / (b.y1 - b.y0)
            if x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x, y end
        end
    end
end

-- OpenMap's stitched map covers many zones at once: map-mode points go map -> world yards -> its canvas
local function stitched()
    local A = _G.OpenMapAPI
    return type(A) == "table" and type(A.CanvasFromWorldPos) == "function" and pc(A.IsStitched) == true and A or nil
end
function P.PlaceStitched(e, A)
    if e.x == nil or e.mode ~= "m" or not (_G.C_Map and _G.C_Map.GetWorldPosFromMapPos) then return end
    local v = vec(e.x / 10000, e.y / 10000)
    local cont, w = pc(_G.C_Map.GetWorldPosFromMapPos, e.m, v)
    local wx, wy = xy(w)
    if type(cont) ~= "number" or not wx then return end
    local cx, cy = pc(A.CanvasFromWorldPos, cont, wx, wy)
    if type(cx) == "number" and type(cy) == "number" then return cx, cy end
end

-- -> pins { { who, x, y, e } }, roster { names in the shown zone }, zoneName
function P.Visible(shown, now)
    now = now or wall()
    local pins, names, zone = {}, {}, nil
    local info = pc(_G.C_Map and _G.C_Map.GetMapInfo, shown)
    zone = type(info) == "table" and info.name or nil
    local A = stitched()
    local keys = {}
    local me = key(unitName("player"))
    for k in pairs(P.pos) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local e = P.pos[k]
        local age = now - e.t
        if age > P.TTL * 2 and e.src == "roster" or age > P.TTL and e.src ~= "roster" then P.pos[k] = nil
        elseif e.x ~= nil and age <= P.TTL then
            local x, y
            if A then x, y = P.PlaceStitched(e, A) end
            if not x then x, y = P.Place(e, shown) end
            -- Blizzard draws the player on its own map; only OpenMap's stitched map needs our map_me arrow
            if x and (k ~= me or A) then pins[#pins + 1] = { who = e.who, x = x, y = y, e = e, me = k == me or nil } end
        elseif e.src == "roster" and zone and e.zone == zone then names[#names + 1] = e.who end
    end
    return pins, names, zone
end

---------------------------------------------------------------- F160: party dots on a dungeon floor
-- -> { { who, x, y (0-1), class } } for the group on floor map uiMap: the client's own read where it gives one, else a guildmate's own
-- TorporSim position (Comm kind P, needs their "position" consent). Non-guild players show only as "Non-guild <Class>". Never stored.
function P.PartyDots(uiMap, now)
    local out = {}
    local n = tonumber(pc(_G.GetNumGroupMembers)) or 0
    if type(uiMap) ~= "number" or n <= 1 then return out end
    now = now or wall()
    local raid = pc(_G.IsInRaid)
    local C = _G.C_Map or {}
    for i = 1, (raid and math.min(n, 40) or math.min(n - 1, 4)) do
        local unit = (raid and "raid" or "party") .. i
        local name = unitName(unit)
        if type(name) == "string" and not (raid and pc(_G.UnitIsUnit, unit, "player")) then
            local cname, cls = pc(_G.UnitClass, unit)
            local guild = ns.Comm and ns.Comm.InGuild and ns.Comm.InGuild(name)
            local x, y = xy(pc(C.GetPlayerMapPosition, uiMap, unit))
            if not (type(x) == "number" and type(y) == "number") or (x == 0 and y == 0) then
                x, y = nil, nil
                local e = guild and P.pos[key(name)]
                if e and e.src ~= "roster" and now - e.t <= P.TTL then x, y = P.Place(e, uiMap) end
            end
            if x then
                out[#out + 1] = { who = guild and full(name) or ("Non-guild " .. (type(cname) == "string" and cname or "player")), x = x, y = y,
                    class = type(cls) == "string" and cls or nil }
            end
        end
    end
    return out
end

---------------------------------------------------------------- F080: death pins
-- Own death pin: the corpse position (C_DeathInfo.GetCorpseMapPosition on PLAYER_DEAD, no combat log), drawn on my own map, never stored
-- or sent anywhere by itself. Guild death pins: consent "deathpins" (explicit opt-in) sends the same spot over Comm kind "K" (same body as
-- "P"); Comm holds it in combat and sends it after. Received only from guildmates (Comm checks), shown DEATH_TTL seconds, at most MAX_DEATHS.
-- A non-guild group member is never named: DeathLabel gives "Non-guild <Class>".
P.DEATH_TTL, P.MAX_DEATHS = 1800, 100
P.deaths = {}                             -- key -> { who, t, mode, m, x, y, zone }
P.showDeaths = true
P.death = nil                             -- my own: { t, mode = "m", m, x, y, zone }

-- Not used yet: for a future group-death feed (TorporSync / site follow-up needs consent text naming the site and C.VERSION.deathpins=2).
function P.DeathLabel(name, cls, guild)
    if guild then return full(name) end
    return "Non-guild " .. (type(cls) == "string" and cls ~= "" and cls or "player")
end

function P.StoreDeath(who, e)
    local k = key(who)
    if k == "" then return false end
    e.who = full(who)
    local old = P.deaths[k]
    if old and old.t > e.t then return false end
    if not old then
        local n = 0
        for _ in pairs(P.deaths) do n = n + 1 end
        if n >= P.MAX_DEATHS then -- full: drop the oldest
            local ok, ot
            for kk, v in pairs(P.deaths) do if not ot or v.t < ot then ok, ot = kk, v.t end end
            P.deaths[ok] = nil
        end
    end
    P.deaths[k] = e
    P.Refresh()
    return true
end

function P.OnDeath(sender, body)
    if not (ns.Consent and ns.Consent.Get("deathpins")) then return false, "consent" end -- theirs come only to those who share too
    local e, why = P.Parse(body, nil, P.DEATH_TTL)
    if not e then return false, why end
    if e.mode ~= "m" then return false, "mode" end
    if key(sender) == key(unitName("player")) then return false, "self" end
    local old = P.deaths[key(sender)]
    local stored = P.StoreDeath(sender, { t = e.t, mode = e.mode, m = e.m, x = e.x, y = e.y, zone = e.zone })
    if stored and not (old and old.t == e.t) then P.AddHeat(e.m, e.x, e.y, true) end
    return stored
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.K = 1 end
if ns.Comm then ns.Comm.Register("K", P.OnDeath, "deathpins") end

---------------------------------------------------------------- F113: death heat + safe cells
-- Session-only tally of where deaths happened, per map in 10x10 cells: counts only, never a name, never saved or sent. My own deaths always count;
-- guildmates' count only while consent "deathpins" is on (turning it off forgets them). "Safe" cells are the ones with no death on record.
P.MAX_HEAT_MAPS, P.CELLS = 60, 10
P.heat = {}              -- map -> { ["cx,cy"] = { own, guild } }
P.showHeat = false       -- display only; a faint red square per hot cell under the dots
function P.AddHeat(map, x, y, guild)
    if type(map) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then return false end
    if not P.heat[map] then
        local n = 0
        for _ in pairs(P.heat) do n = n + 1 end
        if n >= P.MAX_HEAT_MAPS then return false end
        P.heat[map] = {}
    end
    local c = P.CELLS
    local cx, cy = math.max(0, math.min(c - 1, math.floor(x / 10000 * c))), math.max(0, math.min(c - 1, math.floor(y / 10000 * c)))
    local k = cx .. "," .. cy
    local cell = P.heat[map][k] or { own = 0, guild = 0, cx = cx, cy = cy }
    P.heat[map][k] = cell
    if guild then cell.guild = cell.guild + 1 else cell.own = cell.own + 1 end
    return true
end
-- -> { { cx, cy, n } } hottest first (cx, cy 0-9, from the top left)
function P.Heat(map)
    local out, share = {}, ns.Consent and ns.Consent.Get("deathpins")
    for _, cell in pairs(P.heat[map] or {}) do
        local n = cell.own + (share and cell.guild or 0)
        if n > 0 then out[#out + 1] = { cx = cell.cx, cy = cell.cy, n = n } end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end if a.cy ~= b.cy then return a.cy < b.cy end return a.cx < b.cx end)
    return out
end
-- the cells with no death on record (a route hint: walk through these first)
function P.SafeCells(map)
    local hot, out = {}, {}
    for _, h in ipairs(P.Heat(map)) do hot[h.cx .. "," .. h.cy] = true end
    for cy = 0, P.CELLS - 1 do for cx = 0, P.CELLS - 1 do if not hot[cx .. "," .. cy] then out[#out + 1] = { cx = cx, cy = cy } end end end
    return out
end
if ns.On then ns.On("CONSENT", function()
    if ns.Consent and ns.Consent.Get("deathpins") then return end
    for _, cells in pairs(P.heat) do for _, c in pairs(cells) do c.guild = 0 end end
    P.Refresh()
end) end

-- PLAYER_DEAD: read my corpse spot (pcall-wrapped; a secret or missing value gives no pin). -> true | false
function P.OnDead()
    local D, C = _G.C_DeathInfo, _G.C_Map
    if not (D and type(D.GetCorpseMapPosition) == "function" and C) then return false end
    local map = pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return false end
    local x, y = xy(pc(D.GetCorpseMapPosition, map))
    local sv = _G.issecretvalue
    if type(sv) == "function" and (sv(x) or sv(y)) then return false end
    local okn, nx, ny = pcall(function()
        if not (type(x) == "number" and type(y) == "number") or (x == 0 and y == 0) or x ~= x or y ~= y then return nil end
        return math.max(0, math.min(10000, math.floor(x * 10000 + 0.5))), math.max(0, math.min(10000, math.floor(y * 10000 + 0.5)))
    end)
    if not (okn and nx and ny) then return false end
    x, y = nx, ny
    local zone = zoneName()
    P.death = { t = wall(), mode = "m", m = map, x = x, y = y, zone = zone }
    P.AddHeat(map, x, y, false)
    if ns.Consent and ns.Consent.Get("deathpins") and ns.Comm then
        local body = P.Encode("m", map, x, y, zone, P.death.t)
        if body then pcall(ns.Comm.Send, "K", body, { prio = "NORMAL", maxAge = P.DEATH_TTL }) end -- Comm.Pump holds it in combat
    end
    P.Refresh()
    return true
end

-- PLAYER_ALIVE fires on release to a ghost too: the pin stays until the corpse is reached (PLAYER_UNGHOST) or I am alive for good
function P.OnAlive(unghost)
    local g = _G.UnitIsGhost
    if not unghost and type(g) == "function" then local ok, v = pcall(g, "player"); if ok and v then return end end
    if P.death then P.death = nil; P.Refresh() end
end

-- -> pins { { who, x, y (0-1), mins, me, e } } on map `shown`; expired ones are dropped
function P.DeathPins(shown, now)
    now = now or wall()
    local out = {}
    if not P.showDeaths then return out end
    local d = P.death
    if d and d.m == shown then out[#out + 1] = { who = "Your death", x = d.x / 10000, y = d.y / 10000, mins = math.max(0, math.floor((now - d.t) / 60)), me = true, e = d } end
    local share = ns.Consent and ns.Consent.Get("deathpins")
    local keys = {}
    for k in pairs(P.deaths) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local e = P.deaths[k]
        if now - e.t > P.DEATH_TTL then P.deaths[k] = nil
        elseif share and e.m == shown then
            out[#out + 1] = { who = e.who, x = e.x / 10000, y = e.y / 10000, mins = math.max(0, math.floor((now - e.t) / 60)), e = e }
        end
    end
    return out
end

-- Turning deathpins off forgets the deaths I received
if ns.On then ns.On("CONSENT", function() if not (ns.Consent and ns.Consent.Get("deathpins")) then P.deaths = {}; P.Refresh() end end) end

function P.RegisterDeathEvents()
    if not _G.CreateFrame then return end
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e)
            if e == "PLAYER_DEAD" then pcall(P.OnDead) elseif e == "PLAYER_UNGHOST" then pcall(P.OnAlive, true) else pcall(P.OnAlive) end
        end)
        P.deathFrame = f
    end)
end
P.RegisterDeathEvents()

-- F051: "same layer" for a dot's tooltip (pin frame or entry: .name or .who), nil otherwise; never "different layer"
function P.LayerLine(d)
    local L = ns.Layer
    local n = d and (d.name or d.who)
    if L and n and L.Same(n) then return L.SAME end
end

---------------------------------------------------------------- the map
local pool, used, labels = {}, 0, {}
local heatPool = {}
local function canvas()
    local W = ns.MapHost and ns.MapHost() or _G.WorldMapFrame -- F308: our map window while it is open
    if not W then return end
    local sc = W.ScrollContainer
    return (sc and sc.Child) or (type(W.GetCanvas) == "function" and pc(W.GetCanvas, W)) or nil, W
end

function P.Refresh()
    if not P.drawn then return end
    pcall(P.Draw)
end

-- F113: one faint red square per hot cell (strength by count), under the dots
function P.DrawHeat(cv, shown, w, h)
    local cells = P.Heat(shown)
    local top = cells[1] and cells[1].n or 1
    for i, c in ipairs(cells) do
        local f = heatPool[i]
        if not f then
            f = _G.CreateFrame("Frame", nil, cv)
            f.t = f:CreateTexture(nil, "BACKGROUND"); f.t:SetAllPoints()
            f:EnableMouse(false)
            heatPool[i] = f
        end
        if f:GetParent() ~= cv then f:SetParent(cv) end
        f:SetSize(w / P.CELLS, h / P.CELLS)
        f.t:SetColorTexture(0.85, 0.1, 0.1, 0.15 + 0.35 * (c.n / top))
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", cv, "TOPLEFT", c.cx * w / P.CELLS, -c.cy * h / P.CELLS)
        f:Show()
    end
end

function P.Draw()
    local cv, W = canvas()
    if not cv or not _G.CreateFrame then return end
    for i = 1, used do pool[i]:Hide() end
    used = 0
    for i = 1, #heatPool do heatPool[i]:Hide() end
    for _, l in pairs(labels) do l:SetText("") end
    if not W:IsShown() then return end
    local shown = pc(W.GetMapID, W)
    if type(shown) ~= "number" then return end
    local pins, names, zone = {}, {}, nil
    if P.show then pins, names, zone = P.Visible(shown) end -- guild map off: only the guild pins go, my own death pin stays
    for _, d in ipairs(P.DeathPins(shown)) do d.death = true; pins[#pins + 1] = d end
    local w, h = cv:GetWidth(), cv:GetHeight()
    if P.showHeat then P.DrawHeat(cv, shown, w, h) end
    for _, p in ipairs(pins) do
        used = used + 1
        local f = pool[used]
        if not f then
            f = _G.CreateFrame("Frame", nil, cv)
            f:SetSize(14, 14); f:SetFrameLevel((cv:GetFrameLevel() or 0) + 40)
            f.t = f:CreateTexture(nil, "OVERLAY"); f.t:SetAllPoints()
            f:EnableMouse(true)
            f:SetScript("OnEnter", function(self)
                if _G.GameTooltip then
                    _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    _G.GameTooltip:SetText(self.who or "")
                    if self.zone and self.zone ~= "" then _G.GameTooltip:AddLine(self.zone, 1, 1, 1) end
                    local lay = P.LayerLine(self)
                    if lay then _G.GameTooltip:AddLine(lay, 0.5, 0.9, 0.5) end
                    _G.GameTooltip:Show()
                end
            end)
            f:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
            pool[used] = f
        end
        if f:GetParent() ~= cv then f:SetParent(cv); f:SetFrameLevel((cv:GetFrameLevel() or 0) + 40) end -- the host can switch (F308)
        f.who, f.zone, f.name = p.who .. (p.e.lv and (" " .. p.e.lv) or ""), p.e.zone, p.e.who
        if p.death then
            f.who, f.zone = (p.me and p.who or ("Died: " .. p.who)), string.format("%.0f min ago", math.max(0, p.mins or 0))
            f.t:SetTexture(P.DOT); f.t:SetVertexColor(0.85, 0.1, 0.1)
        elseif p.me then f.t:SetTexture(P.ME); f.t:SetVertexColor(1, 1, 1) else f.t:SetTexture(P.DOT); f.t:SetVertexColor(colour(p.e.class)) end
        f:ClearAllPoints()
        f:SetPoint("CENTER", cv, "TOPLEFT", p.x * w, -p.y * h)
        f:Show()
    end
    if #names > 0 then
        local label = labels[W]
        if not label then
            label = W:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            label:SetPoint("BOTTOMLEFT", W, "BOTTOMLEFT", 14, 8)
            label:SetJustifyH("LEFT")
            labels[W] = label
        end
        local list = table.concat(names, ", ", 1, math.min(#names, 8)) .. (#names > 8 and (" +" .. (#names - 8)) or "")
        label:SetText("In " .. tostring(zone) .. ": " .. list)
    end
end

function P.ToggleMap()
    P.show = not P.show
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.guildMapOff = (not P.show) or nil end
    P.Refresh()
    pcall(print, "|cffF0B938TorporSim:|r guild map " .. (P.show and "on" or "off"))
end
function P.SetMap(on) if P.show ~= on then P.ToggleMap() end; return P.show end

---------------------------------------------------------------- John tools (F300). Tools.lua loads after this file: registered again at PLAYER_ENTERING_WORLD
local function pct(v) return math.floor(v * 100 + 0.5) end
function P.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["positions.dungeon"] then return end
    TL.Register("positions.dungeon", { kind = "read", desc = "Inside a dungeon: the instance, the floor map, where I am and the group's dots on it (0-100)",
        returns = "{ inside, instance, floor, me = { x, y } | nil, party = { { who, x, y } } }",
        run = function()
            if not instanceID() then return { inside = false } end
            local mode, map, x, y = P.Read()
            local r = { inside = true, instance = tostring(pc(_G.GetInstanceInfo) or ""):sub(1, 40), party = {} }
            if mode ~= "m" then return r end
            local info = pc(_G.C_Map.GetMapInfo, map)
            r.floor = type(info) == "table" and type(info.name) == "string" and info.name:sub(1, 40) or nil
            r.me = { x = math.floor(x / 100 + 0.5), y = math.floor(y / 100 + 0.5) }
            for i, d in ipairs(P.PartyDots(map)) do if i <= 4 then r.party[i] = { who = d.who:sub(1, 30), x = pct(d.x), y = pct(d.y) } end end
            return r
        end })
    TL.Register("positions.guild_map", { kind = "action", desc = "Show or hide guildmates' dots on the world map", args = { on = { type = "boolean", req = true } },
        returns = "on", run = function(a) return P.SetMap(a.on) end })
    TL.Register("positions.death_pins", { kind = "read", desc = "My own death pin and the guild's death pins (last 30 minutes), x/y 0-100 on their map",
        returns = "{ sharing, own = { x, y, zone } | nil, guild = { { who, x, y, zone, mins } } }",
        run = function()
            local r = { sharing = ns.Consent and ns.Consent.Get("deathpins") or false, guild = {} }
            local d = P.death
            if d then r.own = { x = math.floor(d.x / 100 + 0.5), y = math.floor(d.y / 100 + 0.5), zone = tostring(d.zone or ""):sub(1, 40) } end
            if r.sharing then
                local now, ks = wall(), {}
                for k, e in pairs(P.deaths) do if now - e.t <= P.DEATH_TTL then ks[#ks + 1] = k end end
                table.sort(ks)
                for i = 1, math.min(#ks, 10) do
                    local e = P.deaths[ks[i]]
                    r.guild[i] = { who = e.who:sub(1, 30), x = math.floor(e.x / 100 + 0.5), y = math.floor(e.y / 100 + 0.5), zone = tostring(e.zone or ""):sub(1, 40),
                        mins = math.max(0, math.floor((now - e.t) / 60)) }
                end
            end
            return r
        end })
    TL.Register("positions.death_pins_map", { kind = "action", desc = "Show or hide death pins on the world map (display only; sharing stays the player's own choice in Settings > Privacy)",
        args = { on = { type = "boolean", req = true } }, returns = "on",
        run = function(a) P.showDeaths = a.on and true or false; P.Refresh(); return P.showDeaths end })
    TL.Register("positions.death_heat", { kind = "read", desc = "Where deaths happened on my current map this session (mine, plus guildmates' if they share): the hottest 10x10 cells, counts only, no names",
        returns = "{ map, sharing, hot = { { x, y, n } } } x, y 0-9 from the top left",
        run = function()
            local C = _G.C_Map
            local map = C and pc(C.GetBestMapForUnit, "player")
            local r = { sharing = ns.Consent and ns.Consent.Get("deathpins") or false, hot = {} }
            if type(map) ~= "number" then return r end
            r.map = map
            for i, c in ipairs(P.Heat(map)) do if i <= 8 then r.hot[i] = { x = c.cx, y = c.cy, n = c.n } end end
            return r
        end })
    TL.Register("positions.death_heat_map", { kind = "action", desc = "Show or hide the death heat on the world map (display only)",
        args = { on = { type = "boolean", req = true } }, returns = "on",
        run = function(a) P.showHeat = a.on and true or false; P.Refresh(); return P.showHeat end })
end
P.RegisterTools()

function P.Slash(arg) if tostring(arg or ""):lower():match("^guildmap") then P.ToggleMap(); return true end end

local function hookMap()
    local W = _G.WorldMapFrame
    if not W or P.drawn then return end
    P.drawn = true
    if type(_G.TorporSimDB) == "table" and _G.TorporSimDB.guildMapOff then P.show = false end
    pcall(W.HookScript, W, "OnShow", P.Refresh)
    if type(_G.hooksecurefunc) == "function" then pcall(_G.hooksecurefunc, W, "OnMapChanged", P.Refresh) end
    pcall(P.Draw)
end

---------------------------------------------------------------- timers
function P.Loop()
    pcall(P.Tick)
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(P.EVERY, P.Loop) end
end
function P.DetectLoop()
    if pc(_G.IsInInstance) then pcall(P.LearnBounds) end
    pcall(hookMap); pcall(P.ScanRoster); pcall(P.ScanGroup)
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(60, P.DetectLoop) end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        pcall(f.RegisterEvent, f, "ZONE_CHANGED_NEW_AREA")
        f:SetScript("OnEvent", function()
            pcall(P.LearnBounds)
            pcall(P.RegisterTools)
            if P.started then return end
            P.started = true
            pcall(hookMap)
            if _G.C_Timer and _G.C_Timer.After then
                _G.C_Timer.After(20 + math.random(0, 10), P.Loop)
                _G.C_Timer.After(15, P.DetectLoop)
            end
        end)
        P.frame = f
    end)
end

---------------------------------------------------------------- 4.21 P3B.1: the 4-tier in-dungeon position solver
-- The client restricts C_Map.GetPlayerMapPosition inside Classic dungeons (16001), so the dungeon map needs a second leg:
-- dead-reckoning from the verified entrance portal, clamped onto the extracted WMO corridor grid, with stair/ramp floor
-- switches and zero-drift re-anchors. Ticks at 10 Hz from whoever opens the dungeon window (Tracker.DungeonWindow).
--   tier 1  direct map/world pos, exact
--   tier 2  anchor + integrated facing x speed, clamped to the corridor rects, exact = false
--   tier 3  re-anchored on a known boss/rare/quest NPC or a named subzone room, exact
-- floors: ns.Floors/GuildData floors table: { f = { {n, u} } per floor, entrance = {floor,x,y}, span = {w,h} per floor,
--   walk = { [floor] = { {x0,y0,x1,y1} } }, stairs = { {floor,x,y,r,to,tx,ty} }, rooms = { [subzone] = {floor,x,y} },
--   known = { [npc] = {floor,x,y} }, p = { {boss,floor,x,y} } }. Everything but f/p is optional on public installs.
P.DPS_HZ = 10
P.DPS_SPAN = 100 -- yards across a floor when the floors table carries no span: the clamp still holds the line
P.dps = nil
local function dpsUI(s) local F = s.floors or {}; local f = F.f and F.f[s.floor]; return f and f.u end
local function dpsClamp(rects, x, y)
    if not rects or not rects[1] then return x, y end
    for _, r in ipairs(rects) do if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then return x, y end end
    local bx, by, bd = x, y, math.huge
    for _, r in ipairs(rects) do
        local px = math.max(r[1], math.min(r[3], x)); local py = math.max(r[2], math.min(r[4], y))
        local d = (px - x) * (px - x) + (py - y) * (py - y)
        if d < bd then bd = d; bx, by = px, py end
    end
    return bx, by
end
local function dpsKnown(F, name)
    if not name then return nil end
    local k = tostring(name):lower()
    local r = F.rooms and F.rooms[name]
    if r then return r end
    r = F.known and F.known[name]
    if r then return r end
    for _, p in ipairs(F.p or {}) do if tostring(p[1]):lower() == k then return { floor = p[2], x = p[3], y = p[4] } end end
    return nil
end
function P.DungeonOpen(inst, floors)
    local F = floors or {}
    local ent = F.entrance or { floor = 1, x = 0.5, y = 0.5 }
    P.dps = { inst = inst, floors = F, x = ent.x, y = ent.y, floor = ent.floor or 1, yaw = 0, tier = 0, exact = false, last = nil }
    return P.dps
end
function P.DungeonClose() P.dps = nil end
function P.DungeonState() return P.dps end
function P.DungeonStep(api, t)
    local s = P.dps
    if not s then return nil end
    local F = s.floors or {}
    local ui = dpsUI(s)
    if api and api.mapPos and ui then
        local x, y = api.mapPos(ui)
        -- Midnight-style secret values can be number-typed and raise on compare: scrub with
        -- issecretvalue before any compare, and validate inside a pcall (4.22.1 audit, same as OnDead)
        local sv = _G.issecretvalue
        if not (type(sv) == "function" and (sv(x) or sv(y))) then
            local okv, nx, ny = pcall(function()
                if type(x) ~= "number" or type(y) ~= "number" then return nil end
                if x < 0 or x > 1 or y < 0 or y > 1 then return nil end
                return x, y
            end)
            if okv and nx then
                s.x, s.y, s.tier, s.exact = nx, ny, 1, true
                s.last = t or s.last
                return s
            end
        end
    end
    s.tier, s.exact = math.max(s.tier or 0, 2), false -- the client hides the pos again: we are dead-reckoning now
    local last = s.last
    s.last = t or s.last
    if last and t and t > last then
        local dt = t - last
        local yaw = api and api.facing and api.facing() or s.yaw
        if type(yaw) == "number" then s.yaw = yaw end
        local sp = api and api.speed and api.speed() or 0
        if type(sp) ~= "number" then sp = 0 end
        local span = (F.span and F.span[s.floor]) or { w = P.DPS_SPAN, h = P.DPS_SPAN }
        if dt > 0 and sp > 0 then
            local nx = s.x + math.sin(s.yaw) * sp * dt / (span.w or P.DPS_SPAN)
            local ny = s.y - math.cos(s.yaw) * sp * dt / (span.h or P.DPS_SPAN)
            local hit
            for _, st in ipairs(F.stairs or {}) do
                if st.floor == s.floor and math.abs(nx - st.x) <= (st.r or 0.05) and math.abs(ny - st.y) <= (st.r or 0.05) then hit = st; break end
            end
            if hit then
                s.floor, s.x, s.y = hit.to or s.floor, hit.tx or hit.x, hit.ty or hit.y
            else
                nx, ny = dpsClamp(F.walk and F.walk[s.floor], nx, ny)
                s.x = math.max(0, math.min(1, nx)); s.y = math.max(0, math.min(1, ny))
            end
            s.tier, s.exact = 2, false
        else
            s.tier = math.max(s.tier, 2)
        end
    end
    return s
end
function P.DungeonReanchor(name)
    local s = P.dps
    if not s then return nil end
    local pt = dpsKnown(s.floors or {}, name)
    if not pt then return nil end
    s.x, s.y, s.floor = pt.x or s.x, pt.y or s.y, pt.floor or s.floor
    s.tier, s.exact = 3, true
    return s
end

return P
