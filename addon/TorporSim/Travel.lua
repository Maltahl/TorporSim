-- TorporSim: route chains (F144). The fastest way from where you stand to a plan's first place, over WoW: Forever's own travel graph:
-- walking, the flight points this character knows, boats and zeppelins (half the period as the wait), the Deeprun Tram and portals,
-- the hearthstone (off cooldown, to where you bound it) and your class teleports (spell known, reagent in the bags, off cooldown).
-- Behaviour from wow-forever-cleanroom/specs/naowh-journeys.md and blackthornes-butler.md section 5 (clean-room; no code copied).
-- Data: TorporSimGuildData.travel (TorporSim_Guild, built by tools/build-guild-addon.mjs from the guild-only "fastest" pack: Shortest
-- Path Forever by cjber and ForeverDB by fatedfr, GPL-3.0). Without it nothing changes: Way.lua keeps its own boat/zeppelin crossing.
-- The legs become numbered route pins (Way.lua: the pin, the arrow, the world-map badges) in front of the plan. Known flight points
-- come from this character's own flight map (TAXIMAP_OPENED; read only while it is open). No OnUpdate, no protected calls.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local T = {}
ns.Travel = T

T.RUN, T.MOUNT, T.BEND, T.CAST = 7, 11.2, 1.25, 10 -- yd/s on foot / mounted, walked ways bend, hearth cast seconds
T.HEARTH = 6948
T.CONTINENT = { [0] = "Eastern Kingdoms", [1] = "Kalimdor" }
local VERB = { walk = "Walk or ride", boat = "Take the boat", zeppelin = "Take the zeppelin", tram = "Take the Deeprun Tram", portal = "Take the portal",
    passage = "Go through" }

local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end
local function short(n) return (tostring(n):match("^([^,]+)")) end
function T.MMSS(s) s = math.floor(s + 0.5); return string.format("%d:%02d", math.floor(s / 60), s % 60) end

function T.Graph()
    local d = ns.GD and ns.GD.Data and ns.GD.Data()
    return type(d) == "table" and type(d.travel) == "table" and d.travel or nil
end

---------------------------------------------------------------- world yards <-> zone percent (the pack's zone bounds)
-- a zone name -> its uiMapID in the pack (the client's own lookup first)
function T.ZoneId(name, G)
    local ui = ns.Way and ns.Way.MapByName and ns.Way.MapByName(name)
    if ui then return ui end
    G = G or T.Graph()
    for id, z in pairs(G and G.zones or {}) do if z[1] == name then return id end end
end
function T.ToWorld(G, ui, px, py)
    local z = G and G.zones and G.zones[ui]
    if not z or not px or not py then return nil end
    return { map = z[2], x = z[4] - py / 100 * (z[4] - z[3]), y = z[6] - px / 100 * (z[6] - z[5]) }
end
-- -> uiMapID, zone name, x, y (percent) of the smallest zone holding the point | nil
function T.ToZone(G, p)
    local best, area
    for ui, z in pairs(G and G.zones or {}) do
        if z[2] == p.map and p.x >= z[3] and p.x <= z[4] and p.y >= z[5] and p.y <= z[6] then
            local a = (z[4] - z[3]) * (z[6] - z[5])
            if not best or a < area then best, area = ui, a end
        end
    end
    if not best then return nil end
    local z = G.zones[best]
    return best, z[1], (z[6] - p.y) / (z[6] - z[5]) * 100, (z[4] - p.x) / (z[4] - z[3]) * 100
end

---------------------------------------------------------------- the planner
local function landOf(G, m, x, y)
    for _, l in ipairs(G.land or {}) do if l[1] == m and x >= l[2] and x <= l[3] and y >= l[4] and y <= l[5] then return l[6] end end
    return ""
end
local function usable(s, side) return s == "N" or s == side end
-- links inside the other side's cities are left out both ways (the graph gives links no side)
local ENEMY = { A = { "Orgrimmar", "Undercity", "Thunder Bluff" }, H = { "Darnassus", "Rut'theran", "Ironforge", "Stormwind", "Deeprun" } }
local function linkOk(l, side)
    for _, w in ipairs(ENEMY[side]) do if tostring(l[8] or ""):find(w, 1, true) then return false end end
    return true
end

-- start, dest: { map, x, y, label? } world yards; o = { side = "A"|"H", speed, known = { ids = set, maps = set } | nil (a continent
-- without a snapshot counts every flight point as known), hearth = point | nil (only when off cooldown), teleports = { names } | nil }
-- -> { legs = { { kind, from, to, secs, wait?, name?, a = point, b = point } }, total } | { none = why }
function T.Plan(G, start, dest, o)
    o = o or {}
    local side, speed = o.side == "H" and "H" or "A", o.speed or T.RUN
    if not (G and start and dest) then return { none = "unknown place" } end
    local pts, at = {}, {}
    local function add(k, map, x, y, label) local p = { k = k, map = map, x = x, y = y, label = label }; pts[#pts + 1] = p; at[k] = p; return p end
    add("S", start.map, start.x, start.y, start.label or "where you stand"); add("D", dest.map, dest.x, dest.y, dest.label or "the goal")
    local known = o.known
    for id, n in pairs(G.nodes or {}) do
        if usable(n[5], side) and not (known and known.maps[n[2]] and not known.ids[id]) then add("t" .. id, n[2], n[3], n[4], n[1]) end
    end
    for id, d in pairs(G.docks or {}) do add("d" .. id, d[1], d[2], d[3], d[4]) end
    for i, l in ipairs(G.links or {}) do
        if linkOk(l, side) then add("la" .. i, l[1], l[2], l[3], l[8]); add("lb" .. i, l[4], l[5], l[6], l[8]) end
    end
    if o.hearth then add("H", o.hearth.map, o.hearth.x, o.hearth.y, o.hearth.label or "your inn") end
    local E = {} -- the non-walking edges; walking is any two points on one continent and land
    local function edge(a, b, secs, e) if at[a] and at[b] then E[a] = E[a] or {}; e.b, e.secs = b, secs; table.insert(E[a], e) end end
    for _, h in ipairs(G.hops or {}) do edge("t" .. h[1], "t" .. h[2], h[3], { kind = "fly" }) end
    for _, r in ipairs(G.boats or {}) do
        if usable(r.side, side) then
            for _, s1 in ipairs(r.stops) do for _, s2 in ipairs(r.stops) do
                if s1[1] ~= s2[1] then
                    local ride = ((s2[2] - s1[3]) % r.period + r.period) % r.period
                    edge("d" .. s1[1], "d" .. s2[1], (r.period / 2 + ride) / 1000, { kind = r.kind, wait = r.period / 2000, name = r.name })
                end
            end end
        end
    end
    for i, l in ipairs(G.links or {}) do if linkOk(l, side) then edge("la" .. i, "lb" .. i, l[7], { kind = l[9] or "portal", name = l[8] }) end end
    if o.hearth then edge("S", "H", T.CAST, { kind = "hearth" }) end
    local mine = {}
    for _, n in ipairs(o.teleports or {}) do mine[n] = true end
    for _, t in ipairs(G.tele or {}) do
        if t.to and not t.portal and mine[t.n] then
            local k = "T" .. tostring(t.spell)
            add(k, t.to.map, t.to.x, t.to.y, (t.n:gsub("^Teleport: ", "")))
            edge("S", k, t.cast or T.CAST, { kind = "teleport", name = t.n })
        end
    end
    for _, p in ipairs(pts) do p.land = landOf(G, p.map, p.x, p.y) end
    local walks = G.walks or {}
    -- Dijkstra (a couple of hundred points: the plain O(n^2) scan is enough)
    local dist, prev, done = { S = 0 }, {}, {}
    while true do
        local a
        for k, d in pairs(dist) do if not done[k] and (not a or d < dist[a]) then a = k end end
        if not a or a == "D" then break end
        done[a] = true
        local pa = at[a]
        local function relax(b, secs, e)
            local d = dist[a] + secs
            if not dist[b] or d < dist[b] then dist[b], prev[b] = d, { a = a, e = e, secs = secs } end
        end
        for _, pb in ipairs(pts) do
            if pb ~= pa and pb.k ~= "S" and pb.map == pa.map and pb.land == pa.land then
                local yd = walks[a .. " " .. pb.k] or math.sqrt((pa.x - pb.x) ^ 2 + (pa.y - pb.y) ^ 2) * T.BEND
                relax(pb.k, yd / speed, { kind = "walk" })
            end
        end
        for _, e in ipairs(E[a] or {}) do relax(e.b, e.secs, e) end
    end
    if not dist.D then return { none = side == "A" and "no way there for the Alliance in our data" or "no way there for the Horde in our data" } end
    local steps, k = {}, "D"
    while prev[k] do table.insert(steps, 1, { a = prev[k].a, b = k, e = prev[k].e, secs = prev[k].secs }); k = prev[k].a end
    local legs = {}
    for _, s in ipairs(steps) do
        local last, e = legs[#legs], s.e
        if last and last.kind == e.kind and (e.kind == "fly" or e.kind == "walk") then
            last.to, last.b, last.secs = at[s.b].label, at[s.b], last.secs + s.secs
        else
            legs[#legs + 1] = { kind = e.kind, from = at[s.a].label, to = at[s.b].label, a = at[s.a], b = at[s.b], secs = s.secs, wait = e.wait, name = e.name }
        end
    end
    local out = {}
    for _, l in ipairs(legs) do if not (l.kind == "walk" and l.secs < 15 and #legs > 1) then out[#out + 1] = l end end
    return { legs = out, total = dist.D }
end

-- one leg -> "Fly Stormwind > Menethil Harbor (2:00)" (ASCII: the game font has no arrow)
function T.LegText(l)
    if l.kind == "fly" then return string.format(L["Fly %s > %s (%s)"], short(l.from), short(l.to), T.MMSS(l.secs)) end
    if l.kind == "hearth" then return string.format(L["Hearth to %s (%s cast)"], l.to, T.MMSS(l.secs)) end
    if l.kind == "teleport" then return string.format(L["Cast %s (%s)"], l.name, T.MMSS(l.secs)) end
    if l.wait then return string.format(L["%s to %s (~%s incl. ~%s wait)"], L[VERB[l.kind] or l.kind], l.to, T.MMSS(l.secs), T.MMSS(l.wait)) end
    return string.format("%s to %s (%s)", L[VERB[l.kind] or l.kind], l.to, T.MMSS(l.secs))
end
function T.Text(r)
    if not r or r.none then return string.format(L["No route: %s."], r and r.none or "unknown place") end
    local bits = {}
    for i, l in ipairs(r.legs) do bits[i] = T.LegText(l) end
    return table.concat(bits, "; ") .. ". " .. string.format(L["Total about %s."], T.MMSS(r.total))
end

local SHORT = { fly = "fly", walk = "walk", boat = "boat", zeppelin = "zeppelin", tram = "tram", portal = "portal", passage = "passage", hearth = "hearth",
    teleport = "teleport" }
-- the Guide window's line for a far step: "Fastest: fly > boat > walk, about 6:55" | nil (no data, unknown place, no route)
function T.Summary(ui, x, y, from)
    local G = T.Graph()
    local s, d = G and from and T.ToWorld(G, from.ui, from.x, from.y), G and T.ToWorld(G, ui, x, y)
    if not (s and d) then return nil end
    local r = T.Plan(G, s, d, T.Opts(G))
    if r.none then return nil end
    T.last = r
    local k = {}
    for i, l in ipairs(r.legs) do k[i] = L[SHORT[l.kind] or l.kind] end
    return string.format(L["Fastest: %s, about %s"], table.concat(k, " > "), T.MMSS(r.total))
end

---------------------------------------------------------------- what this character can use now
local function db()
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then return nil end
    if type(c.travel) ~= "table" then c.travel = {} end
    local t = c.travel
    if type(t.taxi) ~= "table" then t.taxi = {} end
    if type(t.taxiMaps) ~= "table" then t.taxiMaps = {} end
    return t
end
function T.Known() local t = db(); return t and { ids = t.taxi, maps = t.taxiMaps } or nil end

local function ready(start, dur)
    start, dur = ns.Safe and ns.Safe(start) or tonumber(start), ns.Safe and ns.Safe(dur) or tonumber(dur)
    if not (start and dur) then return false end -- secret or unknown: not offered
    return dur == 0 or start + dur <= ((_G.GetTime and _G.GetTime()) or 0)
end
local function count(name) local ok, n = pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, name); return ok and tonumber(n) or 0 end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

-- side, speed, known flight points, hearth (bound + off cooldown + in the bags), castable teleports. Cooldowns are read out of combat only.
function T.Opts(G)
    local o = { side = ns.Way and ns.Way.Side and ns.Way.Side() or "A", known = T.Known() }
    local ok, lv = pc(_G.UnitLevel, "player")
    o.speed = ok and tonumber(lv) and lv >= 40 and T.MOUNT or T.RUN
    if inCombat() then return o end
    local h = db() and db().hearth
    if h and G and count(T.HEARTH) > 0 then
        local okc, s, d = pc((_G.C_Container and _G.C_Container.GetItemCooldown) or _G.GetItemCooldown, T.HEARTH)
        local w = T.ToWorld(G, h.ui, h.x, h.y)
        if okc and w and ready(s, d) then w.label = h.name or L["your inn"]; o.hearth = w end
    end
    local tp = {}
    for _, t in ipairs(G and G.tele or {}) do
        if t.spell and t.to and not t.portal then
            local okk, known = pc(_G.IsSpellKnown or _G.IsPlayerSpell, t.spell)
            local reag = true
            for _, r in ipairs(t.reag or {}) do if count(r) < 1 then reag = false end end
            if okk and known and reag then
                local okc, s, d = false, nil, nil
                local CS = _G.C_Spell
                if CS and type(CS.GetSpellCooldown) == "function" then
                    local okx, info = pcall(CS.GetSpellCooldown, t.spell)
                    if okx and type(info) == "table" then okc, s, d = true, info.startTime, info.duration end
                else okc, s, d = pc(_G.GetSpellCooldown, t.spell) end
                if okc and ready(s, d) then tp[#tp + 1] = t.n end
            end
        end
    end
    o.teleports = tp
    return o
end

---------------------------------------------------------------- the chain: legs -> route pins in front of a plan
local function pinAt(G, p, kind, label, where)
    local ui, zone, x, y = T.ToZone(G, p)
    if not ui then return nil end
    return { zone = zone, map = ui, x = x, y = y, kind = kind, label = tostring(label):sub(1, 60), where = where and tostring(where):sub(1, 60) or nil }
end
-- pins (a plan, Way.lua's shape), from = { ui, x, y } (default: where you stand), o (default: T.Opts) -> the pins with a travel pin per
-- leg in front, or nil when there is no data, no position, no route or nothing but walking. Flights, boats, the tram and portals are
-- pinned where you board them; hearth and teleports where they land. A leg to another continent is done once you stand on it.
function T.Chain(pins, from, o)
    local G = T.Graph()
    local first = pins and pins[1]
    if not (G and first and first.x and first.y) then return nil end
    if not from then
        local map, x, y
        if ns.Way and ns.Way.PlayerPos then map, x, y = ns.Way.PlayerPos() end
        from = map and { ui = map, x = x, y = y }
    end
    local s = from and T.ToWorld(G, from.ui, from.x, from.y)
    local ui = first.map or T.ZoneId(first.zone, G)
    local d = ui and T.ToWorld(G, ui, first.x, first.y)
    if not (s and d) then return nil end
    local r = T.Plan(G, s, d, o or T.Opts(G))
    if r.none then return nil end
    local out = {}
    for _, l in ipairs(r.legs) do
        local p
        if l.kind == "hearth" or l.kind == "teleport" then
            p = pinAt(G, l.b, l.kind == "hearth" and "hearth" or "travel", T.LegText(l), l.to)
        elseif l.kind ~= "walk" then
            -- the pin's label stays short (60 characters): "Take the boat to the dock near Auberdine (~3:03)"
            p = pinAt(G, l.a, "travel", l.kind == "fly" and string.format(L["Fly to %s"], short(l.to))
                or string.format("%s to %s (~%s)", L[VERB[l.kind] or l.kind], l.to, T.MMSS(l.secs)), short(l.from))
        end
        if p then
            if l.a.map ~= l.b.map and T.CONTINENT[l.b.map] then p.cross = T.CONTINENT[l.b.map] end
            out[#out + 1] = p
        end
    end
    if #out == 0 then return nil end
    for _, p in ipairs(pins) do out[#out + 1] = p end
    for i, p in ipairs(out) do p.n = i end
    T.last = r
    return out
end

---------------------------------------------------------------- unlearned flight point reminder (F281, spec naowh-travel-small.md s2)
-- Forever lists every flight point as discovered, so "known" is our own snapshot (TAXIMAP_OPENED) plus "talked to a flight master within
-- 50 yd" (GOSSIP_SHOW with a taxi option). Only neutral or own-side points; a node with a 6th field (no discovery bit: battleground
-- flights, tower points) is never reminded. Capitals: only that city's own point while you are inside it. Without a snapshot of the
-- continent we ask for one instead of guessing. Alerts wait for combat and taxis; no OnUpdate (events plus a 5 s ticker).
T.NEAR, T.GOSSIP, T.ALERT_SECS = 400, 50, 10
-- real zone text (GetRealZoneText) -> the city's flight node short name ("Stormwind City" zone, node "Stormwind, Elwynn")
local CAPITAL = { ["Stormwind City"] = "Stormwind", ["Ironforge"] = "Ironforge", ["Darnassus"] = "Darnassus", ["Orgrimmar"] = "Orgrimmar",
    ["Thunder Bluff"] = "Thunder Bluff", ["Undercity"] = "Undercity", ["Silvermoon City"] = "Silvermoon City", ["The Exodar"] = "The Exodar" }
local function rcfg() local t = db(); if not t then return nil end if type(t.remind) ~= "table" then t.remind = {} end if t.remind.on == nil then t.remind.on = true end return t.remind end
local function dist(a, b) local dx, dy = a.x - b.x, a.y - b.y; return math.sqrt(dx * dx + dy * dy) end

-- o = { side, known = { ids, maps }, pos = { map, x, y } world yards, zone = the zone name you stand in }
-- -> { near = { { id, name, dist } } sorted by distance, need = continent name when a flight map must be opened first }
function T.FlightPoints(G, o)
    local r = { near = {} }
    if not (G and o and o.pos and o.pos.map) then return r end
    local known = o.known or { ids = {}, maps = {} }
    local inCity = CAPITAL[tostring(o.zone or "")]
    for id, n in pairs(G.nodes or {}) do
        if n[2] == o.pos.map and usable(n[5], o.side == "H" and "H" or "A") and not n[6] and not known.ids[id] then
            local d = dist(o.pos, { x = n[3], y = n[4] })
            if (inCity and short(n[1]) == inCity) or (not inCity and d <= T.NEAR) then r.near[#r.near + 1] = { id = id, name = n[1], dist = d } end
        end
    end
    table.sort(r.near, function(a, b) return a.dist < b.dist end)
    if #r.near > 0 and not known.maps[o.pos.map] then
        r.near, r.need = {}, T.CONTINENT[o.pos.map] or "this continent"
    end
    return r
end

-- the unlearned points of the zone you just entered (same shape; needs the snapshot like FlightPoints)
function T.ZonePoints(G, o)
    local r = { near = {} }
    if not (G and o and o.pos and o.zone) then return r end
    local known = o.known or { ids = {}, maps = {} }
    local inCity = CAPITAL[o.zone]
    for id, n in pairs(G.nodes or {}) do
        if n[2] == o.pos.map and usable(n[5], o.side == "H" and "H" or "A") and not n[6] and not known.ids[id] then
            local _, zn = T.ToZone(G, { map = n[2], x = n[3], y = n[4] })
            if (inCity and short(n[1]) == inCity) or (not inCity and zn == o.zone) then r.near[#r.near + 1] = { id = id, name = n[1], dist = dist(o.pos, { x = n[3], y = n[4] }) } end
        end
    end
    table.sort(r.near, function(a, b) return a.dist < b.dist end)
    if #r.near > 0 and not known.maps[o.pos.map] then r.near, r.need = {}, T.CONTINENT[o.pos.map] or "this continent" end
    return r
end

-- where you stand in world yards, and the zone name (replaceable in tests)
function T.PlayerWorld()
    local G = T.Graph()
    local map, x, y
    if ns.Way and ns.Way.PlayerPos then map, x, y = ns.Way.PlayerPos() end
    return G and map and T.ToWorld(G, map, x, y) or nil
end
function T.ZoneName()
    local okz, z = pc(_G.GetRealZoneText)
    if okz and type(z) == "string" and z ~= "" then return z end
    local okm, m = pc(_G.GetZoneText)
    return okm and type(m) == "string" and m or nil
end

-- one reminder check -> { text, secs, zone = bool } | nil. Zone entry: the zone's unlearned points once (10 s); then steadily
-- while one is near. Not in combat, on a taxi, or when switched off.
function T.Remind()
    local rc, t = rcfg(), db()
    if not (rc and rc.on) or inCombat() or select(2, pc(_G.UnitOnTaxi, "player")) == true then return nil end
    local G, p = T.Graph(), T.PlayerWorld()
    if not (G and p) then return nil end
    local o = { side = ns.Way and ns.Way.Side and ns.Way.Side() or "A", known = { ids = t.taxi, maps = t.taxiMaps }, pos = p, zone = T.ZoneName() }
    if o.zone and T.seenZone ~= o.zone then
        local z = T.ZonePoints(G, o)
        T.seenZone = o.zone
        if z.need then return { text = string.format(L["Open a flight map on %s so TorporSim can tell which flight points you are missing"], z.need), secs = T.ALERT_SECS, zone = true } end
        if #z.near > 0 then
            return { text = string.format(L["Unlearned flight point in %s: %s"], o.zone, short(z.near[1].name)), secs = T.ALERT_SECS, zone = true }
        end
    end
    local r = T.FlightPoints(G, o)
    if #r.near > 0 then
        return { text = string.format(L["Flight point not learned yet: %s (%.0f yd)"], short(r.near[1].name), r.near[1].dist), secs = 4 }
    end
end

local function showAlert(a)
    if not a then return end
    T.alert = a
    if ns.ClassHelp and ns.ClassHelp.FlightAlert then ns.ClassHelp.FlightAlert(a.text, a.secs) end
end

---------------------------------------------------------------- events: the flight map snapshot, the hearth's bind spot
function T.OnEvent(e)
    local t = db()
    if not t then return end
    if e == "TAXIMAP_OPENED" then
        local C, G = _G.C_TaxiMap, T.Graph()
        local okm, m = pc(_G.GetTaxiMapID)
        local ok, list = pc(C and C.GetAllTaxiNodes, okm and m or nil)
        if not ok or type(list) ~= "table" then return end
        for _, n in ipairs(list) do
            local id, st = tonumber(n.nodeID), tonumber(n.state)
            local gn = id and G and G.nodes and G.nodes[id]
            if gn then t.taxiMaps[gn[2]] = true end -- this continent has a snapshot now: its unlisted points are unknown
            if id and st and st ~= 2 then t.taxi[id] = true end -- Enum.FlightPathState: 0 current, 1 reachable, 2 unreachable
        end
    elseif e == "GOSSIP_SHOW" then
        local G, p = T.Graph(), T.PlayerWorld()
        local GI = _G.C_GossipInfo
        local ok, opts = pc(GI and GI.GetOptions)
        local taxi = false
        for _, op in ipairs(ok and type(opts) == "table" and opts or {}) do if op.type == "taxi" or op.icon == 132057 then taxi = true end end
        if not (taxi and G and p) then return end
        local side = ns.Way and ns.Way.Side and ns.Way.Side() or "A"
        local best, bd = nil, T.GOSSIP
        for id, n in pairs(G.nodes or {}) do
            if n[2] == p.map and usable(n[5], side) and not n[6] then local d = dist(p, { x = n[3], y = n[4] }); if d <= bd then best, bd = id, d end end
        end
        if best then t.taxi[best] = true end
    elseif e == "ZONE_CHANGED_NEW_AREA" or e == "ZONE_CHANGED" or e == "ZONE_CHANGED_INDOORS" or e == "PLAYER_REGEN_ENABLED" or e == "TAXI_NODE_STATUS_CHANGED" then
        showAlert(T.Remind())
    elseif e == "HEARTHSTONE_BOUND" then
        local map, x, y
        if ns.Way and ns.Way.PlayerPos then map, x, y = ns.Way.PlayerPos() end
        if map then
            local okb, name = pc(_G.GetBindLocation)
            t.hearth = { ui = map, x = x, y = y, name = okb and type(name) == "string" and name or nil }
        end
    end
end

local Gd = ns.Guard or function(_, fn) return fn end
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TAXIMAP_OPENED", "HEARTHSTONE_BOUND", "GOSSIP_SHOW", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
        "PLAYER_REGEN_ENABLED", "TAXI_NODE_STATUS_CHANGED" }) do pcall(f.RegisterEvent, f, e) end
    local C = _G.C_Timer
    if C and C.NewTicker then pcall(C.NewTicker, 5, Gd("Travel.Remind", function() showAlert(T.Remind()) end)) end
    f:SetScript("OnEvent", Gd("Travel.OnEvent", function(_, e) T.OnEvent(e) end))
end

---------------------------------------------------------------- John tools (F300)
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("travel.flight_points", { kind = "read", desc = "Flight points near the player that this character has not learned yet",
        returns = "{ points = { { name, yards } }, need = continent name when a flight map must be opened first }",
        run = function()
            local G, p, t = T.Graph(), T.PlayerWorld(), db()
            if not (G and p and t) then return false end
            local r = T.FlightPoints(G, { side = ns.Way and ns.Way.Side and ns.Way.Side() or "A", known = { ids = t.taxi, maps = t.taxiMaps }, pos = p, zone = T.ZoneName() })
            local out = {}
            for i = 1, math.min(#r.near, 5) do out[i] = { name = short(r.near[i].name), yards = math.floor(r.near[i].dist) } end
            return { points = out, need = r.need }
        end })
    TL.Register("travel.flight_reminder", { kind = "action", desc = "Turn the unlearned flight point reminder on or off",
        args = { on = { type = "boolean", req = true } }, returns = "{ on }",
        run = function(a) local rc = rcfg(); if not rc then return false end rc.on = a.on and true or false; return { on = rc.on } end })
    local place = { zone = { type = "string", req = true, max = 60 }, x = { type = "number", req = true, min = 0, max = 100 },
        y = { type = "number", req = true, min = 0, max = 100 } }
    TL.Register("travel.route", { kind = "read", desc = "The fastest way from where the player stands to a place (flights they know, boats, hearth, teleports)",
        args = place, returns = "{ text, total (s) } | false",
        run = function(a)
            local G = T.Graph()
            local map, x, y = ns.Way.PlayerPos()
            local s, ui = G and map and T.ToWorld(G, map, x, y), T.ZoneId(a.zone, G)
            local d = G and ui and T.ToWorld(G, ui, a.x, a.y)
            if not (s and d) then return false end
            local r = T.Plan(G, s, d, T.Opts(G))
            return { text = T.Text(r):sub(1, 300), total = r.total and math.floor(r.total) or nil }
        end })
    TL.Register("travel.go", { kind = "action", desc = "Start a route to a place: the travel legs as numbered pins, then the place",
        args = { zone = place.zone, x = place.x, y = place.y, label = { type = "string", max = 60 } }, returns = "{ steps }",
        run = function(a)
            local label = a.label or a.zone
            return { steps = ns.Way.PlanStart(label, { { n = 1, zone = a.zone, x = a.x, y = a.y, kind = "travel", label = label } }) }
        end })
end

return T
