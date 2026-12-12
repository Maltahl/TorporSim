-- TorporSim: F405 follow a dungeon/raid route stop by stop. Pure state machine over a Journal.DungeonMap route (guild data Floors.lua:
-- Full, Full with quests, Skip to X); JournalView's Map tab draws the current stop, this file decides.
--   stops: the route's steps without the quests already turned in; spots (x/y 0-1 on the floor's map) get a marker, the rest are text
--   done by: enter = you are inside the instance; floor = the client's floor id (Journal.FloorFor: uiMap, then subzone name) equals the
--     stop's floor; boss = killed this lockout (Journal.Killed); quest = turned in; any spot = your map position within RADIUS of it
--   floor: the last floor the client could name; an unknown map id or subzone keeps it (probe fallback). Z-based floor pick is F408
--     (needs /tsim floorprobe to prove UnitPosition gives a Z inside Forever instances): not used here.
--   markers: Pin.lua arbiter, owner "follow" (own owner after "route", never John's route pin), only OUTSIDE instances and only where
--     C_Map.CanSetUserWaypointOnMap says true for the stop's map (a dungeon floor map from outside is unproven); entering an instance lets it go.
--     Inside, the Map tab marks the current stop on the floor picture instead.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local RF = {}
ns.RouteFollow = RF
RF.RADIUS = 0.03 -- map fraction (0-1) of the floor picture

local function J() return ns.Journal end

-- dm = Journal.DungeonMap, idx = route number, opts { inst = { n, r } for the lockout start } -> state or nil
function RF.Start(dm, idx, opts)
    local rt = dm and dm.routes and dm.routes[tonumber(idx) or 0]
    if not rt then return nil end
    local stops = {}
    for _, st in ipairs(rt.steps or {}) do
        if J().StepState(st) ~= "done" then stops[#stops + 1] = st end
    end
    if #stops == 0 then return nil end
    return { dungeon = dm.name, route = rt.name, kind = rt.kind, stops = stops, i = 1, floor = dm.start or 1, inst = opts and opts.inst }
end

function RF.Current(s) if s and not s.done then return s.stops[s.i] end end

local function advance(s)
    s.i = s.i + 1
    if s.i > #s.stops then s.done = true end
end
function RF.Next(s) if s and not s.done then advance(s); s.hold = s.i end end
function RF.Back(s) if s then s.done = nil; s.i = math.max(1, s.i - 1); s.hold = s.i end end

local function since(s)
    local now = (_G.time or os.time)()
    return s.inst and J().Since(s.inst, now) or (now - 3600)
end

local function complete(s, st, pos)
    if st.kind == "enter" then return J().InInstance() end
    if st.kind == "floor" then return st.floor ~= nil and s.floor == st.floor end
    if st.kind == "boss" and s.dungeon and J().Killed(s.dungeon, st.text, since(s)) then return true end
    if st.kind == "quest" and J().StepState(st) == "done" then return true end
    if st.kind ~= "boss" and st.kind ~= "quest" and st.x and st.y and pos and tonumber(pos.x) and tonumber(pos.y) and st.floor == s.floor and st.kind ~= "floor" then
        local dx, dy = pos.x - st.x, pos.y - st.y
        return dx * dx + dy * dy <= RF.RADIUS * RF.RADIUS
    end
    return false
end

-- one tick: take in the client's floor, finish the stops that are done. pos = { x, y } on the current floor's map (optional)
function RF.Update(s, dm, pos)
    if not s or s.done then return end
    local here = J().FloorFor(dm)
    if here then s.floor = here end
    while not s.done do
        local c = complete(s, s.stops[s.i], pos)
        if s.hold == s.i then -- picked by hand (Next/Back): stays until its condition has been false once
            if c then return end
            s.hold = nil
        elseif c then advance(s)
        else return end
    end
end

-- the current stop as a pin request (percent) or nil when it has no spot
function RF.Marker(s, dm)
    local st = RF.Current(s)
    local f = st and st.x and st.y and dm and dm.floors[st.floor]
    if not f then return nil end
    return { floor = st.floor, uiMap = f.uiMap, map = f.uiMap, x = st.x * 100, y = st.y * 100, title = st.text, key = "route:" .. tostring(s.route) .. ":" .. s.i }
end

-- ask the arbiter for the current stop; false = nothing asked (no spot, inside an instance, no arbiter)
function RF.Place(s, dm)
    local m, P = RF.Marker(s, dm), ns.Pin
    if not (P and P.Request) then return false end
    if J().InInstance() then RF.Stop(s); return false end
    local C = _G.C_Map
    local ok, can = pcall(C and C.CanSetUserWaypointOnMap or function() return false end, m and m.uiMap)
    if not (m and m.uiMap and ok and can == true) then RF.Stop(s); return false end
    P.Request("follow", m)
    s.requested = true
    return true
end

function RF.Stop(s)
    local P = ns.Pin
    if s and s.requested and P and P.Release then P.Release("follow") end
    if s then s.requested = nil end
end
