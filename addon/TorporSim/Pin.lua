-- TorporSim: the one map pin (F048). Clean-room specs wow-forever-cleanroom/specs/waypoint-step-handoff.md and naowh-core-small.md
-- section C (behaviour only; nothing copied from TomTom, Questie, RXPGuides or NaowhForever).
-- The client holds one user waypoint. Owners ask for it here and never call the pin API themselves (Way.Native is the only caller):
--   priority corpse > guide > route > marks > bounty (F111, stays until you arrive or unpin) > paste > smart (F049 vendor/repair/trainer stop) > attune. A lower request is stored and comes back when the higher one is released.
--   Polite clear: we only clear a pin the client still holds where we read it back after setting it; a pin moved by the player or
--   another addon is left alone (ours = false) and not re-placed until the owner's step changes.
--   No pin writes in combat or while the world map is open (the map redraws its pin inside the change and taints it): the last
--   request waits for PLAYER_REGEN_ENABLED / the frame after the map closes. Inside instances nothing is placed (no positions).
--   A step on another continent pins the boat/zeppelin dock (Way.CrossLeg) instead and says so once.
--   Ghost: the corpse takes the pin until you are alive again. TomTom (when loaded, Settings "pinTomTom"): only the current pin is
--   mirrored, the previous mirror is removed first. Arrival: NAVIGATION_DESTINATION_REACHED close to the client clearing our pin.
--   /way lines (typed, pasted, John's Copy /way) become "paste" steps. Quests are never super-tracked (taint).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local P = {}
ns.Pin = P

P.ORDER = { "corpse", "guide", "polestar", "route", "follow", "marks", "bounty", "paste", "smart", "attune" }
P.HOLD = 2 -- seconds: a clear this close to the reached event is arrival
P.req, P.arrive = {}, {}
P.state = nil -- { owner, key, map, x, y (asked), wantMap/wantX/wantY (the owner's point), gotX, gotY, ours, setAt, cross, far }
local pending, mirrorUid, reachedAt, clearedBy, clearedAt = false, nil, nil, nil, nil
local noticed = {}

local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function now() local f = _G.GetTime; if type(f) == "function" then local ok, v = pcall(f); if ok and tonumber(v) then return v end end return (_G.time or os.time)() end
local function safe(v) if ns.Safe then return ns.Safe(v) end return tonumber(v) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function mapOpen() local WM = _G.WorldMapFrame; return type(WM) == "table" and type(WM.IsShown) == "function" and WM:IsShown() and true or false end
local function inInstance() -- battlegrounds have positions: not paused there
    local f = _G.IsInInstance
    if type(f) ~= "function" then return false end
    local ok, i, t = pcall(f)
    return ok and i and t ~= "pvp" and true or false
end

local function save()
    local db = _G.TorporSimCharDB
    if type(db) ~= "table" then return end
    local s = P.state
    db.pin = s and { owner = s.owner, key = s.key, map = s.map, x = s.x, y = s.y, gotX = s.gotX, gotY = s.gotY, setAt = s.setAt, ours = s.ours } or nil
end

-- what the client holds now -> map, x, y (percent) | nil (no pin) | nil, nil, nil, true (the client cannot say)
local function client()
    local C = _G.C_Map
    if not (C and type(C.GetUserWaypoint) == "function") then return nil, nil, nil, true end
    local ok, p = pcall(C.GetUserWaypoint)
    if not ok then return nil, nil, nil, true end
    if type(p) ~= "table" then return nil end
    local pos = p.position
    local x, y = pos and safe(pos.x), pos and safe(pos.y)
    if not (x and y) and pos and type(pos.GetXY) == "function" then local ok2, a, b = pcall(pos.GetXY, pos); if ok2 then x, y = safe(a), safe(b) end end
    if not (x and y) then return nil, nil, nil, true end
    return p.uiMapID, x * 100, y * 100
end
local function close(a, b) return a and b and math.abs(a - b) < 0.01 end
-- is the client's pin still the one we set (and read back)?
local function ours()
    local s = P.state
    if not s or s.ours == false then return false end
    local m, x, y, unknown = client()
    if unknown then return true end -- cannot read back: trust our state
    return m == s.map and close(x, s.gotX) and close(y, s.gotY) or false
end
P.Ours = ours

---------------------------------------------------------------- TomTom: only the current pin, the previous mirror removed first
local function mirrorOn() local S = ns.Settings; return not (S and S.Get and S.Get("pinTomTom") == false) end
local function mirror(pt)
    local T = _G.TomTom
    if type(T) ~= "table" then mirrorUid = nil; return false end
    if mirrorUid ~= nil then pc(T.RemoveWaypoint, T, mirrorUid); mirrorUid = nil end
    if not (pt and mirrorOn()) or type(T.AddWaypoint) ~= "function" then return false end
    local ok, uid = pcall(T.AddWaypoint, T, pt.map, pt.x / 100, pt.y / 100, { title = "TorporSim: " .. tostring(pt.title or ""), persistent = false })
    if ok and uid ~= nil and uid ~= false then mirrorUid = uid; return true end
    return false
end
function P.Mirrored() return mirrorUid ~= nil end

---------------------------------------------------------------- continents
local function continentOf(map)
    local C = _G.C_Map
    for _ = 1, 8 do
        if not (map and C and type(C.GetMapInfo) == "function") then return nil end
        local ok, i = pcall(C.GetMapInfo, map)
        if not ok or type(i) ~= "table" then return nil end
        if i.mapType == 2 then return i.name end
        map = i.parentMapID
    end
end
local function playerMap()
    local C = _G.C_Map
    if not (C and type(C.GetBestMapForUnit) == "function") then return nil end
    local ok, m = pcall(C.GetBestMapForUnit, "player")
    return ok and m or nil
end
local function zoneName(map)
    local C = _G.C_Map
    if not (C and type(C.GetMapInfo) == "function") then return nil end
    local ok, i = pcall(C.GetMapInfo, map)
    return ok and type(i) == "table" and i.name or nil
end

---------------------------------------------------------------- applying the top request
local function keyOf(pt) return pt.key ~= nil and tostring(pt.key) or string.format("%s:%.1f:%.1f", tostring(pt.map), pt.x, pt.y) end
local function top()
    for _, o in ipairs(P.ORDER) do if P.req[o] then return o, P.req[o] end end
end
function P.Owner() local s = P.state; if s and s.owner and P.req[s.owner] then return s.owner end return (top()) end

local function clearPolite()
    local s = P.state
    if not s then return end
    if ours() then local C = _G.C_Map; if C then pc(C.ClearUserWaypoint) end; P.state = nil
    else s.ours, s.owner = false, nil end
    save()
end

-- -> placed (true | false | "deferred"), mirrored
local function apply()
    local owner, pt = top()
    if inCombat() or mapOpen() then pending = true; return "deferred", false end
    pending = false
    if not owner then clearPolite(); mirror(nil); return false, false end
    if inInstance() then pending = true; return false, false end
    local key, s = keyOf(pt), P.state
    if s and s.owner == owner and s.key == key and s.wantMap == pt.map and s.wantX == pt.x and s.wantY == pt.y then
        return s.ours ~= false, mirrorUid ~= nil -- same step: never re-placed, also not after the player moved it
    end
    local wasOurs = s ~= nil and ours() -- our previous pin: cleared below when this step places none
    local target, cross, far = pt, nil, nil
    local here, there = continentOf(playerMap()), continentOf(pt.map)
    if here and there and here ~= there then
        local W = ns.Way
        local leg = W and W.CrossLeg and W.CrossLeg(here, there, W.Side and W.Side() or "A", { zone = pt.zone or zoneName(pt.map), x = pt.x, y = pt.y, map = pt.map })
        local dep = leg and W.MapByName and W.MapByName(leg.dep[1])
        if dep then target, cross = { map = dep, x = leg.dep[2], y = leg.dep[3], title = string.format("%s %s -> %s", leg.by, leg.dep[4], leg.arr[4]) }, true
        else far = true end
        local nk = owner .. "|" .. key
        if not noticed[nk] then
            noticed[nk] = true
            say(string.format(L["%s is on the other continent (%s)%s"], tostring(pt.title or L["The next step"]), there,
                cross and string.format(L["; pinned the %s at %s first"], leg.by, leg.dep[4]) or ""))
        end
    end
    P.state = { owner = owner, key = key, wantMap = pt.map, wantX = pt.x, wantY = pt.y, map = target.map, x = target.x, y = target.y,
        gotX = target.x, gotY = target.y, setAt = (_G.GetServerTime and select(2, pcall(_G.GetServerTime))) or (_G.time or os.time)(), ours = false, cross = cross, far = far }
    local placed = false
    if not far then
        local W = ns.Way
        placed = W and W.Native and W.Native({ map = target.map, x = target.x, y = target.y, text = target.title }) or false
        if placed then
            local m, x, y = client() -- read back: the client may round
            if m then P.state.map, P.state.gotX, P.state.gotY = m, x, y end
            P.state.ours = true
        end
    end
    if not placed and wasOurs then local C = _G.C_Map; if C then pc(C.ClearUserWaypoint) end end -- never leave the old step pinned
    save()
    return placed, far and false or mirror(target)
end

-- owner asks for the pin at pt { map, x, y (percent), title, key, zone } -> placed (true/false/"deferred"/"stored"), mirrored
function P.Request(owner, pt)
    if type(pt) ~= "table" or not (tonumber(pt.x) and tonumber(pt.y) and pt.map) then return false, false end
    P.req[owner] = pt
    local o = top()
    if o ~= owner then return "stored", false end
    return apply()
end
function P.Release(owner)
    if not P.req[owner] then return false end
    P.req[owner] = nil
    apply()
    return true
end
-- a click on a point we already pin removes it; anything else (also a hand-placed pin on that spot) places ours
function P.Toggle(owner, pt)
    local r = P.req[owner]
    if r and P.Owner() == owner and r.map == pt.map and close(r.x, pt.x) and close(r.y, pt.y) and ours() then P.Release(owner); return false end
    P.Request(owner, pt)
    return true
end
function P.OnArrive(owner, fn) P.arrive[owner] = fn end
function P.Flush() if pending then apply() end end

-- per tick (Way's route ticker, Guide's ticker): notice a pin someone else moved
function P.Check()
    local s = P.state
    if s and s.ours and not ours() then s.ours = false; save() end
end

-- the arrow's text when it cannot point: "~ other continent"; nil otherwise (inside instances the arrow hides)
function P.Arrow()
    if inInstance() then return nil end
    local s = P.state
    if s and s.owner and (s.cross or s.far) then return L["~ other continent"] end
end

---------------------------------------------------------------- events
local function arrived(owner)
    P.state = nil; save()
    local fn = P.arrive[owner]
    if fn then pcall(fn) else P.Release(owner) end
end

local function corpse()
    local D, map = _G.C_DeathInfo, playerMap()
    if not (D and type(D.GetCorpseMapPosition) == "function" and map) then return end
    local ok, v = pcall(D.GetCorpseMapPosition, map)
    if not ok or type(v) ~= "table" then return end
    local x, y = safe(v.x), safe(v.y)
    if not (x and y) and type(v.GetXY) == "function" then local ok2, a, b = pcall(v.GetXY, v); if ok2 then x, y = safe(a), safe(b) end end
    if x and y then P.Request("corpse", { map = map, x = x * 100, y = y * 100, title = L["Your corpse"], key = "corpse" }) end
end
local function ghost() local f = _G.UnitIsGhost; if type(f) ~= "function" then return false end local ok, v = pcall(f, "player"); return ok and v and true or false end

function P.MapHidden()
    local T = _G.C_Timer
    if not pending then return end
    local fn = function() if pending and not mapOpen() then apply() end end
    if T and type(T.After) == "function" then T.After(0, fn) else fn() end -- the frame after, never inside the map's hide
end

function P.OnEvent(e)
    if e == "PLAYER_REGEN_ENABLED" then if pending then apply() end
    elseif e == "PLAYER_ENTERING_WORLD" then apply()
    elseif e == "PLAYER_DEAD" then corpse()
    elseif e == "PLAYER_ALIVE" then if ghost() then corpse() else P.Release("corpse") end
    elseif e == "PLAYER_UNGHOST" then P.Release("corpse")
    elseif e == "NAVIGATION_DESTINATION_REACHED" then
        reachedAt = now()
        if clearedBy and clearedAt and now() - clearedAt <= P.HOLD then local o = clearedBy; clearedBy = nil; reachedAt = nil; arrived(o) end
    elseif e == "USER_WAYPOINT_UPDATED" or e == "SUPER_TRACKING_CHANGED" then
        local s = P.state
        if not (s and s.ours and s.owner) then return end
        local m, _, _, unknown = client()
        if m == nil and not unknown then -- our pin is gone: arrival when the game says we reached it, else the player cleared it
            if reachedAt and now() - reachedAt <= P.HOLD then reachedAt = nil; return arrived(s.owner) end
            s.ours = false; save()
            clearedBy, clearedAt = s.owner, now() -- the reached event may still come right after
        elseif not ours() then s.ours = false; save() end
    elseif e == "PLAYER_LOGIN" then
        local db = _G.TorporSimCharDB
        if not P.state and type(db) == "table" and type(db.pin) == "table" then P.state = db.pin; P.state.owner = nil end -- polite clear after /reload
        local WM = _G.WorldMapFrame
        if WM and type(WM.HookScript) == "function" then pc(WM.HookScript, WM, "OnHide", function() P.MapHidden() end) end
        P.RegisterWay()
    end
end

---------------------------------------------------------------- arrival rules (pure; Guide/Way/the Torpor guide markers use them)
-- radius in yards; negative = done when farther than that ("leave the area")
function P.Arrived(d, radius)
    d, radius = tonumber(d), tonumber(radius)
    if not (d and radius) then return false end
    if radius < 0 then return d > -radius end
    return d <= radius
end
-- objective-progress guard: true only when the count went up since the last look (standing at the camp is not progress)
P.last = {}
function P.Progress(key, count)
    count = tonumber(count)
    if not count then return false end
    local prev = P.last[key]
    P.last[key] = count
    return prev ~= nil and count > prev
end
-- nearest of many ({ d = yards }), with hysteresis: switch only when the new one is >10% or >15 yd closer -> index
function P.Pick(cands, cur)
    local best, bd
    for i, c in ipairs(cands or {}) do local d = tonumber(c.d); if d and (not bd or d < bd) then best, bd = i, d end end
    local cc = cur and cands[cur] and tonumber(cands[cur].d)
    if not best or not cc or best == cur then return best or cur end
    if bd < cc * 0.9 or cc - bd > 15 then return best end
    return cur
end
-- the levelling-torpor pack's step markers ({ type, map, x, y, label }) -> the points that may take the pin, in order.
-- danger and escape are warnings drawn by the guide, never the pin.
P.MARKER_PIN = { ["goto"] = true, path = true, npc = true, object = true }
function P.FromMarkers(markers)
    local out = {}
    for _, m in ipairs(markers or {}) do
        if type(m) == "table" and P.MARKER_PIN[m.type] and tonumber(m.map) and tonumber(m.x) and tonumber(m.y) then
            out[#out + 1] = { map = tonumber(m.map), x = tonumber(m.x), y = tonumber(m.y), title = m.label, type = m.type }
        end
    end
    return out
end

---------------------------------------------------------------- /way lines
P.CAPITALS = { "Stormwind City", "Ironforge", "Darnassus", "Orgrimmar", "Undercity", "Thunder Bluff" }
local function norm(s) return (tostring(s):lower():gsub("['`]", "")) end
local function names()
    local seen, out = {}, {}
    local function add(n) if type(n) == "string" and n ~= "" and not seen[n] then seen[n] = true; out[#out + 1] = n end end
    for _, z in ipairs(type(ns.Zones) == "table" and ns.Zones or {}) do add(z.name) end
    for _, n in pairs(ns.Way and ns.Way.ZONES or {}) do add(n) end
    for _, n in ipairs(P.CAPITALS) do add(n) end
    return out
end
local function title(s)
    s = tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|H.-|h", ""):gsub("|h", ""):gsub("|", "")
    return (s:match("^[%s,]*(.-)%s*$") or ""):sub(1, 60)
end
local function coord(s) return tonumber((s:gsub(",", "."))) end

-- the text after "/way" -> { map, x, y, title } | nil, reason
function P.ParseOne(body, curMap, list)
    body = tostring(body or ""):match("^%s*(.-)%s*$")
    local map
    local id, r = body:match("^#(%d+)%s+(.*)$")
    if id then map, body = tonumber(id), r end
    local zone, a, b, rest = body:match("^(.-)%s*(%d+[%.,]?%d*)[%s,]+(%d+[%.,]?%d*)(.*)$")
    if not a then return nil, L["/way needs two numbers: /way [zone] x y [title]"] end
    local x, y = coord(a), coord(b)
    if not (x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100) then return nil, string.format(L["coordinate out of range (0-100): %s %s"], a, b) end
    if not map then
        if zone == "" then
            map = curMap or playerMap()
            if not map then return nil, L["no current map: name the zone (/way Elwynn Forest 45 67)"] end
        else
            local z, hits = norm(zone), {}
            for _, n in ipairs(list or names()) do
                local k = norm(n)
                if k == z then hits = { n }; break end
                if k:sub(1, #z) == z then hits[#hits + 1] = n end
            end
            if #hits == 0 then return nil, string.format(L["unknown zone: %s"], zone) end
            if #hits > 1 then table.sort(hits); return nil, string.format(L["several zones match %s: %s"], zone, table.concat(hits, ", ")) end
            local W = ns.Way
            map = W and W.MapByName and W.MapByName(hits[1])
            if not map then return nil, string.format(L["this client does not know %s"], hits[1]) end
            zone = hits[1]
        end
    end
    return { map = map, x = x, y = y, title = title(rest), zone = zone ~= "" and zone or nil }
end

-- one or more "/way ..." lines -> list of steps | nil, reason (one bad line places none); empty -> nil
function P.Parse(text, curMap, list)
    if type(text) ~= "string" then return nil end
    local out = {}
    for line in text:gmatch("[^\r\n]+") do
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" then
            local body = line:match("^/[wW][aA][yY]%s+(.*)$")
            if not body then return nil, string.format(L["not a /way line: %s"], line:sub(1, 40)) end
            local s, err = P.ParseOne(body, curMap, list)
            if not s then return nil, err end
            out[#out + 1] = s
        end
    end
    if #out == 0 then return nil end
    return out
end

-- pasted /way lines -> paste steps, the first one pinned; the next on arrival or P.PasteNext. -> number of steps, message
P.paste = nil
local function pastePin()
    local p = P.paste
    local s = p.steps[p.i]
    P.Request("paste", { map = s.map, x = s.x, y = s.y, zone = s.zone, title = s.title ~= "" and s.title or string.format("/way %.0f/%.0f", p.i, #p.steps), key = "paste" .. p.i })
end
function P.Paste(text, curMap)
    local steps, err = P.Parse(text, curMap)
    if not steps then err = err or L["/way needs two numbers: /way [zone] x y [title]"]; say(err); return 0, err end
    P.paste = { steps = steps, i = 1 }
    pastePin()
    local msg = string.format(L["/way: %.0f step(s); the pin is on the first"], #steps)
    say(msg)
    return #steps, msg
end
function P.PasteNext()
    local p = P.paste
    if not p then return false end
    p.i = p.i + 1
    if p.i > #p.steps then P.paste = nil; P.Release("paste"); return true end
    pastePin()
    return true
end
P.OnArrive("paste", function() if not P.PasteNext() then P.Release("paste") end end) -- a find pin has no list: reached = done
P.OnArrive("attune", function() local W = ns.Way; if W and W.Next then W.Next() end end)
P.OnArrive("route", function() local W = ns.Way; if W and W.RouteArrived then W.RouteArrived() end end)

-- /way for players without TomTom: only when no other addon has taken it
function P.RegisterWay()
    for k, v in pairs(_G) do
        if type(k) == "string" and k ~= "SLASH_TORPORSIMWAY1" and k:find("^SLASH_") and type(v) == "string" and v:lower() == "/way" then return false end
    end
    if type(_G.SlashCmdList) ~= "table" then return false end
    _G.SLASH_TORPORSIMWAY1 = "/way"
    _G.SlashCmdList.TORPORSIMWAY = function(msg) P.Paste("/way " .. tostring(msg or "")) end
    return true
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST",
        "USER_WAYPOINT_UPDATED", "SUPER_TRACKING_CHANGED", "NAVIGATION_DESTINATION_REACHED" }) do pcall(f.RegisterEvent, f, e) end
    local G = ns.Guard or function(_, fn) return fn end
    f:SetScript("OnEvent", G("Pin.OnEvent", function(_, e) P.OnEvent(e) end))
end

return P
