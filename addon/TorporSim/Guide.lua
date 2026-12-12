-- TorporSim: guide runner for TSIM-GUIDE1 strings (docs/plans/2026-12-07-john-trained.md "John guides -> addon").
-- A guide = { title, steps = { { t = go|kill|loot|talk|accept|turnin|note, text, zone, x, y, npc?, item?, n?, quest?, hint? } } } made by the site
-- from pack facts. It comes from /tsim import (Import.lua dispatches TSIM-GUIDE1 here) or from an inbox answer's `guide` field (John.lua).
-- One guide is active at a time (TorporSimDB.guide.active, survives /reload) and the last 5 wait in the history. The current step has a
-- pin (the game's own map pin + distance arrow through the Pin.lua arbiter, mirrored to TomTom) and the step list window shows it with a
-- direction word. A step completes by itself when: you arrive (go, talk), QUEST_ACCEPTED / quest in the log (accept), QUEST_TURNED_IN
-- (turnin), the quest objective count is reached (kill), the item count is reached (loot); notes are manual. Manual Back/Next always work.
-- Attunement steps stay in Way.lua. No OnUpdate: events, one 2 s ticker while a guide is active, coalesced bag/quest checks.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local G = {}
ns.Guide = G

G.MAX_STEPS, G.MAX_STRING, G.HISTORY = 60, 16384, 5
G.ARRIVE = 1.5 -- map percent (about 40 yards on a typical zone map) when the client cannot give yards
G.ARRIVE_YARDS = 35
local OPTS = { mountChoice = true, mountSave = true, mountFarm = true, epicChoice = true, epicSave = true, epicFarm = true }
local TYPES = { go = true, kill = true, loot = true, talk = true, accept = true, turnin = true, complete = true, note = true }
local BAD = L["Invalid guide string: copy the whole guide string (TSIM-GUIDE1) again"]

local function now() return (_G.time or os.time)() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end

---------------------------------------------------------------- decode
local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function uint(v, max) v = num(v); return v and v >= 1 and v == math.floor(v) and v <= max and v or nil end
-- shown text: "|" would start a colour/link escape in the game's fonts; punctuation the fonts cannot draw becomes ASCII
local function shown(v, max)
    if type(v) ~= "string" then return nil end
    v = v:sub(1, max)
    if ns.Plain then v = ns.Plain(v) end
    return (v:gsub("|", "||"))
end

local function cleanStep(e)
    if type(e) ~= "table" or not TYPES[e.t] then return nil end
    local text = shown(e.text, 200)
    if not text or text == "" then return nil end
    local st = { t = e.t, text = text }
    local zone = shown(e.zone, 48)
    if zone and zone ~= "" then st.zone = zone end
    local x, y = num(e.x), num(e.y)
    if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then st.x, st.y = x, y end -- a step without a known place gets no waypoint
    st.npc = shown(e.npc, 48)
    st.item = uint(e.item, 4294967295) or shown(e.item, 48)
    st.n, st.quest = uint(e.n, 9999), uint(e.quest, 4294967295)
    local hint = shown(e.hint, 120)
    -- the cut may fall inside a UTF-8 character: drop the dangling lead/continuation bytes
    if hint and #hint >= 120 then
        local n = #hint
        local i = n
        while i > 1 and hint:byte(i) >= 128 and hint:byte(i) < 192 do i = i - 1 end
        local lead = hint:byte(i)
        local need = lead >= 240 and 4 or lead >= 224 and 3 or lead >= 192 and 2 or 1
        if lead >= 192 and n - i + 1 < need then hint = hint:sub(1, i - 1) end
    end -- F139: an optional one-line tip the site took from pack facts (never made up); shown under the step
    if hint and hint ~= "" then st.hint = hint end
    if OPTS[e.opt] then st.opt, st.need = e.opt, uint(e.need, 4294967295) end
    return st
end
-- the optional mount gold steps stay out by their setting (mountFarm, mountSave, epicFarm, epicSave: all on by default; the site only sends epic fund
-- steps when the character chose Save now there) or when you already carry the gold they are for. The save-or-wait question is answered on
-- the site, so the addon always leaves both questions (level 1 and level 40) out.
local function farmOut(st)
    if not OPTS[st.opt] then return false end
    local S = ns.Settings
    local function off(k) return S and S.Get and S.Get(k) == false end
    if st.opt == "mountFarm" and off("mountFarm") then return true end
    if st.opt == "epicFarm" and off("epicFarm") then return true end
    if st.opt == "epicSave" and off("epicSave") then return true end
    if st.opt == "mountSave" and off("mountSave") then return true end
    if st.opt == "epicChoice" or st.opt == "mountChoice" then return true end
    local ok, m = pc(_G.GetMoney)
    return st.need ~= nil and ok and type(m) == "number" and m >= st.need or false
end
G.FarmOut = farmOut

-- -> { title, steps } | nil, message
function G.Decode(s)
    if type(s) ~= "string" then return nil, BAD end
    if not ns.UnpackString then return nil, L["Import is not loaded"] end
    local json, err = ns.UnpackString(s, { "TSIM-GUIDE1" }, G.MAX_STRING)
    if not json then
        if err == L["Not a TorporSim string"] then return nil, BAD end
        return nil, err
    end
    local ok, t = pcall(ns.JsonDecode, json)
    if not ok or type(t) ~= "table" or type(t.steps) ~= "table" then return nil, BAD end
    local steps, farm = {}, nil
    for i = 1, math.min(#t.steps, 4 * G.MAX_STEPS) do
        local st = cleanStep(t.steps[i])
        if st and farmOut(st) then if st.opt ~= "epicChoice" and st.opt ~= "mountChoice" then farm = farm or st end
        elseif st and #steps < G.MAX_STEPS then steps[#steps + 1] = st end
    end
    if #steps == 0 and farm then steps[1] = farm end -- a guide of only the gold step still imports
    if #steps == 0 then return nil, L["This guide has no steps"] end
    return { title = shown(t.title, 80) or L["Guide"], steps = steps }
end

---------------------------------------------------------------- saved state
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB.guide
    if type(d) ~= "table" then d = {}; _G.TorporSimDB.guide = d end
    if type(d.history) ~= "table" then d.history = {} end
    return d
end
local function valid(g)
    if type(g) ~= "table" or type(g.title) ~= "string" or type(g.steps) ~= "table" or #g.steps == 0 then return false end
    g.i = math.max(1, math.min(#g.steps, math.floor(tonumber(g.i) or 1)))
    return true
end
function G.Active()
    local d = db()
    if d.active ~= nil and not valid(d.active) then d.active = nil end
    return d.active
end
function G.History()
    local d = db()
    local keep = {}
    for _, g in ipairs(d.history) do if valid(g) and #keep < G.HISTORY then keep[#keep + 1] = g end end
    d.history = keep
    return keep
end
function G.Step() local a = G.Active(); return a and a.steps[a.i] end
local function key(g) return g.title .. "\n" .. #g.steps end

local function archive(g)
    if not g then return end
    local h = G.History()
    for i = #h, 1, -1 do if key(h[i]) == key(g) then table.remove(h, i) end end
    table.insert(h, 1, g)
    while #h > G.HISTORY do table.remove(h) end
end

---------------------------------------------------------------- position, distance, direction
function G.MapOf(st)
    if st and tonumber(st.map) then return tonumber(st.map) end -- Torpor guide steps carry the client uiMapID
    local W = ns.Way
    return st and st.zone and W and W.MapByName and W.MapByName(st.zone) or nil
end

-- yards between two points of one map when the client can tell
local function yards(map, x1, y1, x2, y2)
    local C, V = _G.C_Map, _G.CreateVector2D
    if not (C and type(C.GetWorldPosFromMapPos) == "function" and type(V) == "function") then return nil end
    local ok, _, a = pcall(C.GetWorldPosFromMapPos, map, V(x1 / 100, y1 / 100))
    local ok2, _, b = pcall(C.GetWorldPosFromMapPos, map, V(x2 / 100, y2 / 100))
    if not (ok and ok2 and type(a) == "table" and type(b) == "table") then return nil end
    local dx, dy = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0)
    return math.sqrt(dx * dx + dy * dy)
end

-- -> distance (yards when known, else map percent), isYards | nil when the step has no place or the player is on another map
function G.Distance(st, env)
    if not (st and st.x and st.y and env and env.x and env.y) then return nil end
    local m = G.MapOf(st)
    if not m or env.map ~= m then return nil end
    local y = yards(m, env.x, env.y, st.x, st.y)
    if y then return y, true end
    local dx, dy = env.x - st.x, env.y - st.y
    return math.sqrt(dx * dx + dy * dy), false
end

local function arrived(st, env)
    local d, isYards = G.Distance(st, env)
    return d ~= nil and d <= (isYards and G.ARRIVE_YARDS or G.ARRIVE)
end

local NAMES = { [0] = "ahead", "ahead-right", "right", "behind-right", "behind", "behind-left", "left", "ahead-left" }
-- direction word to the step from where the player faces (GetPlayerFacing is counter-clockwise from north; map y grows southwards)
function G.Bearing(env, st)
    local f = _G.GetPlayerFacing
    if type(f) ~= "function" or not (env and env.x and st and st.x) then return nil end
    local ok, facing = pcall(f)
    facing = ok and num(facing)
    if not facing then return nil end
    local theta = math.atan2(st.x - env.x, -(st.y - env.y)) -- clockwise from north
    local sector = math.floor((theta + facing) / (math.pi / 4) + 0.5) % 8
    return NAMES[sector]
end

---------------------------------------------------------------- completion rules
-- env: map, x, y (player, map percent), accepted / turnedIn (quest id of the event being handled), inLog(q), flagged(q),
-- objective(q, npc) -> { fulfilled, required } | nil, count(item)
function G.StepDone(st, env)
    if type(st) ~= "table" or type(env) ~= "table" then return false end
    local t, q = st.t, st.quest
    if st.opt and farmOut(st) then return true end -- gold reached or the option turned off since the import
    if t == "go" or t == "talk" then return arrived(st, env) end
    if t == "accept" then return q ~= nil and (env.accepted == q or env.inLog(q) or env.flagged(q)) end
    if t == "turnin" then return q ~= nil and (env.turnedIn == q or env.flagged(q)) end
    if t == "complete" then return q ~= nil and (env.turnedIn == q or env.flagged(q) or env.complete(q)) end
    if t == "kill" then
        local o = q and env.objective(q, st.npc)
        if not o or (o.required or 0) <= 0 then return false end
        return o.fulfilled >= (st.n or o.required)
    end
    if t == "loot" then return st.item ~= nil and env.count(st.item) >= (st.n or 1) end
    return false
end

function G.Env(ev)
    local W = ns.Way
    local map, x, y
    if W and W.PlayerPos then map, x, y = W.PlayerPos() end
    local Q = _G.C_QuestLog
    return { map = map, x = x, y = y, accepted = ev and ev.accepted, turnedIn = ev and ev.turnedIn,
        inLog = function(q)
            local ok, i = pc(Q and Q.GetLogIndexForQuestID, q)
            return ok and i ~= nil and i ~= 0 or false
        end,
        flagged = function(q)
            local ok, v = pc(Q and Q.IsQuestFlaggedCompleted, q)
            return ok and v == true
        end,
        complete = function(q)
            local ok, v = pc(Q and Q.IsComplete, q)
            return ok and v == true
        end,
        objective = function(q, npc)
            local ok, list = pc(Q and Q.GetQuestObjectives, q)
            if not ok or type(list) ~= "table" or #list == 0 then return nil end
            local pick = list[1]
            if npc then
                local lo = npc:lower()
                for _, o in ipairs(list) do if type(o.text) == "string" and o.text:lower():find(lo, 1, true) then pick = o; break end end
            end
            return { fulfilled = tonumber(pick.numFulfilled) or 0, required = tonumber(pick.numRequired) or 0, finished = pick.finished }
        end,
        count = function(item)
            local ok, n = pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, item)
            return ok and tonumber(n) or 0
        end }
end

---------------------------------------------------------------- pin (Pin.lua arbiter, owner "guide"; it mirrors to TomTom)
local function clearPin()
    if G.pinned and ns.Pin then ns.Pin.Release("guide") end
    G.pinned = false
end

function G.Pin()
    local st = G.Step()
    local map = st and st.x and st.y and G.MapOf(st)
    if not map then clearPin(); return false end
    local P = ns.Pin
    if not P then return false end
    local a = G.Active()
    local placed, mirrored = P.Request("guide", { map = map, x = st.x, y = st.y, zone = st.zone, title = st.text, key = "guide" .. tostring(a and a.i) })
    G.pinned = true
    return placed == true or placed == "deferred" or mirrored or false
end

---------------------------------------------------------------- running
local function refresh() if G.Refresh then pcall(G.Refresh) end end

local function ensureTicker()
    local C = _G.C_Timer
    if G.Active() then
        if not G.ticker and C and type(C.NewTicker) == "function" then
            local ok, t = pcall(C.NewTicker, 2, ns.Guard and ns.Guard("Guide.Tick", function() G.Tick() end) or function() G.Tick() end)
            if ok then G.ticker = t end
        end
    elseif G.ticker then
        pc(G.ticker.Cancel, G.ticker); G.ticker = nil
    end
end

-- F293: a Torpor guide's step markers on the world map and minimap (Marks draws, the guide owns the pin)
local function unmark()
    if G.marked and ns.Marks then pcall(ns.Marks.Clear, true) end
    G.marked = false
end
local function mark()
    local pts = G.TorporPoints and G.TorporPoints()
    if pts and #pts > 0 and ns.Marks then G.marked = true; pcall(ns.Marks.Set, pts, false, true) else unmark() end
end

local function moved()
    G.Pin(); mark(); refresh(); ensureTicker()
end

function G.Finish()
    local d = db()
    local a = G.Active()
    if a then
        a.i, a.done = #a.steps, true
        d.active = nil
        archive(a)
        say(string.format(L["Guide done: %s"], a.title))
    end
    clearPin(); unmark(); refresh(); ensureTicker()
    if a and a.torpor and a.torpor.next then G.TorporStart(a.torpor.g, a.torpor.next) end -- F293: the next part of the route
end

-- complete the current step(s) the world already satisfies; one event only completes one step. -> true when it moved
function G.Check(ev)
    local a = G.Active()
    if not a then return false end
    local env = G.Env(ev or {})
    local did = false
    for _ = 1, #a.steps do
        if not G.StepDone(a.steps[a.i], env) then break end
        did = true
        env.accepted, env.turnedIn = nil, nil
        if a.i >= #a.steps then G.Finish(); return true end
        a.i = a.i + 1
    end
    if did then moved() end
    return did
end

function G.Next()
    local a = G.Active()
    if not a then return false end
    if a.i >= #a.steps then G.Finish(); return true end
    a.i = a.i + 1; moved()
    return true
end
function G.Back()
    local a = G.Active()
    if not a or a.i <= 1 then return false end
    a.i = a.i - 1; moved()
    return true
end
function G.Goto(k)
    local a = G.Active()
    k = tonumber(k)
    if not a or not k or k < 1 or k > #a.steps or k ~= math.floor(k) then return false end
    a.i = k; moved()
    return true
end

-- i: the first step (a Torpor guide starts after the quests you have done)
function G.Start(g, i)
    local d = db()
    local a = G.Active()
    if a and key(a) ~= key(g) then archive(a) end
    d.active = { title = g.title, steps = g.steps, i = math.max(1, math.min(#g.steps, tonumber(i) or 1)), at = now(), torpor = g.torpor }
    moved()
    G.Check({})
    if G.Open then pcall(G.Open) end
end

function G.Import(s)
    local g, err = G.Decode(s)
    if not g then return false, err end
    G.Start(g)
    return true, string.format(L["Guide \"%s\" started: %d steps"], g.title, #g.steps)
end

function G.Resume(k)
    local h = G.History()
    local g = h[tonumber(k) or 0]
    if not g then return false end
    table.remove(h, tonumber(k))
    local a = G.Active()
    if a then archive(a) end
    g.done = nil
    db().active = g
    moved()
    if G.Open then pcall(G.Open) end
    return true
end

function G.Clear()
    local a = G.Active()
    if a then
        db().active = nil
        if a.i > 1 then archive(a) end
    end
    clearPin(); unmark(); refresh(); ensureTicker()
end

-- the 2 s ticker: arrival checks (go/talk) and the direction line
function G.Tick()
    if not G.Active() or inCombat() then return end
    if ns.Pin then ns.Pin.Check() end -- a pin someone else moved is not re-placed until the step changes
    G.Check({})
    refresh()
end

-- bag / quest-log events come in bursts: one check 0.5 s after the first
function G.Flush() G.later = false; G.Check({}) end
local function later()
    if G.later then return end
    G.later = true
    local C = _G.C_Timer
    if C and type(C.After) == "function" then C.After(0.5, ns.Guard and ns.Guard("Guide.Flush", G.Flush) or G.Flush) end
end

function G.OnEvent(e, a, b)
    if e == "PLAYER_ENTERING_WORLD" then
        local a = G.Active()
        if a then
            moved()
            local k = a.title .. "#" .. a.i -- F294: once per guide position
            if G.hinted ~= k and G.Behind() then
                G.hinted = k
                say(L["Your quest log is ahead of the Torpor guide: /tsim guide rejoin picks up from it"])
            end
        end
    elseif not G.Active() then return
    elseif e == "PLAYER_REGEN_ENABLED" then
        if ns.Pin then ns.Pin.Flush() end
    elseif e == "QUEST_ACCEPTED" then G.Check({ accepted = b or a }) -- Classic: (index, id); Mainline: (id)
    elseif e == "QUEST_TURNED_IN" then G.Check({ turnedIn = a })
    elseif e == "UNIT_QUEST_LOG_CHANGED" then if a == "player" then later() end
    elseif e == "BAG_UPDATE" or e == "QUEST_LOG_UPDATE" or e == "QUEST_WATCH_UPDATE" then later()
    elseif e == "ZONE_CHANGED" or e == "ZONE_CHANGED_INDOORS" or e == "ZONE_CHANGED_NEW_AREA" then G.Check({}); refresh()
    end
end


---------------------------------------------------------------- F293 Torpor guides (guild data tguide: TorporGuides.lua from the levelling-torpor pack)
-- A route part = one guide: its steps for your class and race, the pin on the step's place, its markers (npc, goto, path, object and the
-- Hardcore danger/escape warnings) on the world map and minimap for this and the next steps, the arrow on the current step. When a part
-- ends the next one starts. Guild-only data: without TorporSim_Guild the buttons say where to get it.
G.TORPOR = { "adventure", "speedrun", "hardcore" }
G.MARK_STEPS = 8 -- steps ahead with markers on the map (Marks holds 24 points)
local TACT = { accept = "accept", turnin = "turnin", complete = "complete" }
local MKIND = { accept = "pickup", turnin = "turnin", complete = "objective", go = "travel", note = "objective" }

local function zoneName(map)
    local C = _G.C_Map
    local ok, i = pc(C and C.GetMapInfo, map)
    return ok and type(i) == "table" and type(i.name) == "string" and i.name or nil
end
function G.TorporData()
    local GD = ns.GD
    local d = GD and GD.Data and GD.Data()
    return type(d) == "table" and type(d.tguide) == "table" and d.tguide or nil
end

-- a pack route part -> runner steps for this class and race (Where.lua's tag rules): quest steps by their action, a step with a place
-- for the pin -> go, else a note you click past. Gold options follow the runner's rules (the save-or-wait choice stays out).
function G.TorporSteps(route, class, race)
    local Wh, P, out = ns.Where, ns.Pin, {}
    for _, s in ipairs(type(route) == "table" and type(route.s) == "table" and route.s or {}) do
        if type(s) == "table" and type(s.t) == "string" and not (s.w and Wh and Wh.ForMe and not Wh.ForMe(s, class, race)) then
            local marks = {}
            for _, m in ipairs(type(s.m) == "table" and s.m or {}) do
                if type(m) == "table" and tonumber(m[2]) and tonumber(m[3]) and tonumber(m[4]) then
                    marks[#marks + 1] = { type = m[1], map = tonumber(m[2]), x = tonumber(m[3]), y = tonumber(m[4]), label = type(m[5]) == "string" and m[5] or nil }
                end
            end
            local pin = P and P.FromMarkers and P.FromMarkers(marks)[1]
            local t = TACT[s.k] and s.q and TACT[s.k] or pin and "go" or "note"
            local st = cleanStep({ t = t, text = s.wn and (s.t .. " - " .. s.wn) or s.t, x = pin and pin.x, y = pin and pin.y, quest = s.q, opt = s.o, need = s.c })
            if st and not farmOut(st) then
                if pin then st.map, st.zone = pin.map, zoneName(pin.map) end
                if #marks > 0 then st.marks = marks end
                out[#out + 1] = st
            end
        end
    end
    return out
end

local function player()
    local okL, lv = pc(_G.UnitLevel, "player")
    local okR, _, race = pc(_G.UnitRace, "player")
    local okC, _, class = pc(_G.UnitClass, "player")
    return okL and tonumber(lv) or 1, okR and race or nil, okC and class or nil
end

-- F294 rejoin: the steps reordered from the live quest log and the completed quests. The steps up to the last quest step the world
-- already satisfies stay (muted, behind you), except a turn-in for a quest still in your log: it comes back right there. After that
-- point a quest step already done drops out, and so do the later steps of a quest you left behind (its accept was before that point
-- and the quest is neither in the log nor done). -> steps, first step
function G.Rejoin(steps, env)
    local front, left = 0, {}
    for i, st in ipairs(steps) do if st.quest and G.StepDone(st, env) then front = i end end
    for i = 1, front do
        local st = steps[i]
        if st.t == "accept" and st.quest and not G.StepDone(st, env) then left[st.quest] = true end
    end
    local head, back, tail = {}, {}, {}
    for i, st in ipairs(steps) do
        local q = st.quest
        if i <= front then
            if q and st.t ~= "accept" and not G.StepDone(st, env) and env.inLog(q) then back[#back + 1] = st else head[#head + 1] = st end
        elseif not (q and (G.StepDone(st, env) or (left[q] and not env.inLog(q)))) then tail[#tail + 1] = st end
    end
    local from = #head + 1
    for _, t in ipairs({ back, tail }) do for _, st in ipairs(t) do head[#head + 1] = st end end
    return head, math.min(from, math.max(1, #head))
end

-- F294: the part of a guide your quest log is in: the most of its quests in the log (a tie goes to the later part); nil when none.
-- A part you have outlevelled by more than 5 does not count: a stale low quest left in the log must not pull you back there.
local function logPick(parts, env, lv)
    local best, most = nil, 0
    for _, r in ipairs(parts) do
        local seen, n = {}, 0
        local live = (tonumber(r.hi) or 0) + 5 >= lv
        for _, s in ipairs(live and type(r.s) == "table" and r.s or {}) do
            local q = type(s) == "table" and tonumber(s.q)
            if q and not seen[q] then seen[q] = true; if env.inLog(q) then n = n + 1 end end
        end
        if n > 0 and (n > most or (n == most and (tonumber(r.lo) or 0) >= (tonumber(best.lo) or 0))) then best, most = r, n end
    end
    return best, most
end

-- which = adventure | speedrun | hardcore (default adventure); id = one part by its id (the next part). -> true, message | false, why
-- Without id the part is the one your quest log is in (F294 rejoin), else the one for your level and race.
function G.TorporStart(which, id)
    which = which or "adventure"
    local tg = G.TorporData()
    if not tg then return false, L["The Torpor guides come with the guild data (TorporSim_Guild): get it on the guild site"] end
    local lv, race, class = player()
    local env, r, inLog = G.Env({}), nil, 0
    for _, x in ipairs(type(tg.r) == "table" and tg.r or {}) do if id and x.id == id then r = x end end
    if not id then
        local mine = {}
        for _, x in ipairs(type(tg.r) == "table" and tg.r or {}) do
            local forRace = type(x.races) ~= "table"
            for _, rc in ipairs(forRace and {} or x.races) do if rc == race then forRace = true end end
            if x.g == which and forRace then mine[#mine + 1] = x end
        end
        r, inLog = logPick(mine, env, lv)
        r = r or ns.Where and ns.Where.RoutePick and ns.Where.RoutePick(mine, lv, race)
    end
    local steps = r and G.TorporSteps(r, class, race) or {}
    if #steps == 0 then return false, string.format(L["No Torpor guide \"%s\" for this character in the guild data"], tostring(which)) end
    local names = type(tg.names) == "table" and tg.names or {}
    local g = { title = string.format("%s - %s (%.0f-%.0f)", names[r.g] or r.g, r.n, r.lo, r.hi), torpor = { g = r.g, id = r.id, next = r.next } }
    local from
    g.steps, from = G.Rejoin(steps, env)
    G.lastFrom = inLog > 0 and "log" or "level"
    G.Start(g, from)
    local msg = string.format(L["Guide \"%s\" started: %d steps"], g.title, #g.steps)
    if inLog > 0 then msg = msg .. " " .. string.format(L["(picked up from your quest log: %.0f of its quests in it)"], inLog) end
    return true, msg
end

-- F294: start the running Torpor guide (or the last one, else Adventure) again from the live quest log
function G.TorporRejoin(which)
    if not which then
        local a = G.Active()
        which = a and a.torpor and a.torpor.g
        if not which then for _, h in ipairs(G.History()) do if h.torpor then which = h.torpor.g; break end end end
    end
    return G.TorporStart(which)
end

-- F294: the running Torpor guide is behind your quest log (a later quest step is already done)
function G.Behind()
    local a = G.Active()
    if not (a and a.torpor) then return false end
    local env = G.Env({})
    for i = a.i + 1, #a.steps do
        local st = a.steps[i]
        if st.quest and G.StepDone(st, env) then return true end
    end
    return false
end

-- the markers of the current and the next steps for Marks: { map, x, y, zone, label, n = step, kind, current }
function G.TorporPoints()
    local a = G.Active()
    if not (a and a.torpor) then return nil end
    local out, cur = {}, false
    for i = a.i, math.min(#a.steps, a.i + G.MARK_STEPS - 1) do
        local st = a.steps[i]
        for _, m in ipairs(type(st.marks) == "table" and st.marks or {}) do
            if #out >= 24 then return out end
            local warn = m.type == "danger" or m.type == "escape"
            local here = i == a.i and not warn and not cur and m.x == st.x and m.y == st.y
            if here then cur = true end
            out[#out + 1] = { map = m.map, x = m.x, y = m.y, zone = st.zone, label = m.label, n = i, kind = warn and m.type or MKIND[st.t], current = here or nil }
        end
    end
    return out
end

---------------------------------------------------------------- F143 quest tour optimizer
-- Orders the pickups and hand-ins you still have to do so the walk is short: nearest free stop first, then a move-one-stop pass that keeps
-- every rule (a quest is picked up before it is handed in; a chain quest after its earlier quest is handed in). Pure; distances are map
-- percent on one map and a flat penalty between maps, so the zone you stand in comes before another zone. The ordered tour runs as a guide
-- (the arrow, pin and auto-advance of the runner above), so it needs no window of its own.
G.TOUR_MAX = 40
local TOUR_KIND = { pickup = "accept", turnin = "turnin" }
local TOUR_JUMP = 1000 -- percent-equivalent cost of changing map

local function tourStop(e)
    if type(e) ~= "table" or not TOUR_KIND[e.kind] then return nil end
    local q, x, y = uint(e.quest, 4294967295), num(e.x), num(e.y)
    if not (q and x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100) then return nil end
    local s = { quest = q, kind = e.kind, x = x, y = y, map = G.MapOf(e), text = shown(e.text, 200) or "", npc = shown(e.npc, 48), zone = shown(e.zone, 48) }
    if type(e.after) == "table" then
        s.after = {}
        for _, a in ipairs(e.after) do local u = uint(a, 4294967295); if u and #s.after < 8 then s.after[#s.after + 1] = u end end
    end
    return s
end

local function legCost(a, b)
    if a.map and b.map and a.map ~= b.map then return TOUR_JUMP end
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

-- total cost of walking `list` in order from `start` ({ map, x, y } or nil)
function G.TourLength(list, start)
    local total, prev = 0, start and start.x and { map = start.map, x = start.x, y = start.y } or nil
    for _, s in ipairs(list or {}) do
        if prev then total = total + legCost(prev, s) end
        prev = s
    end
    return total
end

local function feasible(list)
    local at = {}
    for i, s in ipairs(list) do at[s.kind .. s.quest] = i end
    for i, s in ipairs(list) do
        if s.kind == "turnin" and at["pickup" .. s.quest] and at["pickup" .. s.quest] > i then return false end
        if s.kind == "pickup" then
            for _, a in ipairs(s.after or {}) do
                local t = at["turnin" .. a]
                if t and t > i then return false end
            end
        end
    end
    return true
end

-- stops = { { quest, kind = "pickup" | "turnin", map | zone, x, y, text, npc, after = { quest ids handed in first } } }
-- -> { order = stops, length, listed = the length of the order you gave }
function G.Tour(stops, start)
    local list = {}
    for _, e in ipairs(type(stops) == "table" and stops or {}) do
        local s = tourStop(e)
        if s and #list < G.TOUR_MAX then list[#list + 1] = s end
    end
    local origin = start and num(start.x) and num(start.y) and { map = start.map, x = start.x, y = start.y } or nil
    local out = { order = {}, length = 0, listed = G.TourLength(list, origin) }
    if #list == 0 then return out end
    local placed, rest = {}, {}
    for i, s in ipairs(list) do rest[i] = s end
    local function ready(s)
        for _, p in ipairs(placed) do if p == s then return false end end
        local seen = {}
        for _, p in ipairs(placed) do seen[p.kind .. p.quest] = true end
        local need = {}
        if s.kind == "turnin" then need[#need + 1] = "pickup" .. s.quest end
        for _, a in ipairs(s.after or {}) do need[#need + 1] = "turnin" .. a end
        for _, k in ipairs(need) do
            if not seen[k] then
                for _, r in ipairs(rest) do if r ~= s and r.kind .. r.quest == k then return false end end
            end
        end
        return true
    end
    local prev = origin
    while #rest > 0 do
        local best, bi, bd
        for i, s in ipairs(rest) do
            if ready(s) then
                local d = prev and legCost(prev, s) or 0
                if not bd or d < bd then best, bi, bd = s, i, d end
            end
        end
        if not best then best, bi = rest[1], 1 end -- a loop in the rules: keep the given order for what is left
        table.remove(rest, bi)
        placed[#placed + 1] = best
        prev = best
    end
    -- move one stop to a better place while every rule still holds (a few passes: at most TOUR_MAX stops)
    for _ = 1, 4 do
        local better = false
        for i = 1, #placed do
            local cur = G.TourLength(placed, origin)
            local s = table.remove(placed, i)
            local bestAt, bestLen = i, cur
            for j = 1, #placed + 1 do
                if j ~= i then
                    table.insert(placed, j, s)
                    local len = G.TourLength(placed, origin)
                    if len < bestLen - 1e-9 and feasible(placed) then bestAt, bestLen = j, len end
                    table.remove(placed, j)
                end
            end
            table.insert(placed, bestAt, s)
            if bestAt ~= i then better = true end
        end
        if not better then break end
    end
    out.order, out.length = placed, G.TourLength(placed, origin)
    return out
end

-- the pickups and hand-ins left in the running guide (from its current step on) that have a place, with the chain order the quest data knows
function G.TourStops()
    local a = G.Active()
    if not a then return {} end
    local stops, handed = {}, {}
    for i = a.i, #a.steps do
        local st = a.steps[i]
        if st.quest and st.x and st.y and (st.t == "accept" or st.t == "turnin") then
            local e = { quest = st.quest, kind = st.t == "accept" and "pickup" or "turnin", map = st.map, zone = st.zone, x = st.x, y = st.y, text = st.text, npc = st.npc }
            if e.kind == "pickup" then
                local QG = ns.QuestGraph
                local ent = QG and QG.Entry and QG.Entry(st.quest)
                if ent then
                    e.after = {}
                    for _, p in ipairs(ent.pg or {}) do if handed[p] then e.after[#e.after + 1] = p end end
                    for _, p in ipairs(ent.ps or {}) do if handed[p] then e.after[#e.after + 1] = p end end
                end
            else
                handed[st.quest] = true
            end
            stops[#stops + 1] = e
        end
    end
    return stops
end

-- runs an ordered tour as a guide (accept / turnin steps) -> true | false, why
function G.TourStart(tour)
    local order = type(tour) == "table" and tour.order or {}
    if #order == 0 then return false, L["Nothing to tour: no pickups or hand-ins with a place are left in this guide"] end
    local steps = {}
    for i, s in ipairs(order) do
        steps[i] = { t = TOUR_KIND[s.kind], text = s.text ~= "" and s.text or ((s.kind == "pickup" and "Take quest " or "Hand in quest ") .. s.quest),
            zone = s.zone, x = s.x, y = s.y, map = s.map, npc = s.npc, quest = s.quest }
    end
    local a = G.Active()
    G.Start({ title = "Tour: " .. ((a and a.title) or "quests"):sub(1, 40), steps = steps })
    return true, string.format(L["Tour started: %.0f stops"], #steps)
end

---------------------------------------------------------------- window
local ROW_H, VISIBLE = 22, 9
local TH = ns.Theme

local function rowText(i, st, cur)
    local base = string.format("%d. %s", i, st.text)
    if i < cur then return TH.Hex("muted", base) end
    if i == cur then return TH.Hex("gold", base) end
    return base
end

-- F144: a step in another zone -> the fastest way there (Travel.lua: flights, boats, hearth...), planned once per step
function G.TravelLine(st, env)
    local T = ns.Travel
    local to = G.MapOf(st) or (T and T.ZoneId and st.zone and T.ZoneId(st.zone))
    if not (T and T.Summary and to and st.x and env and env.map and env.map ~= to) then return nil end
    local k = to .. ":" .. st.x .. ":" .. st.y .. "@" .. env.map -- a new zone (you took the boat) plans again
    if G.travelKey ~= k then G.travelKey, G.travelText = k, T.Summary(to, st.x, st.y, { ui = env.map, x = env.x, y = env.y }) end
    return G.travelText
end

local function infoText()
    local a, st = G.Active(), G.Step()
    if not st then return L["No guide running. Paste a guide string with /tsim import, or ask John."] end
    local env = G.Env({})
    local bits = { string.format(L["Step %d/%d"], a.i, #a.steps) .. " - " .. (L[st.t] or st.t) }
    if st.zone then bits[#bits + 1] = st.zone .. (st.x and string.format(" %.1f, %.1f", st.x, st.y) or "") end
    local d, isYards = G.Distance(st, env)
    if d then
        local dir = G.Bearing(env, st)
        bits[#bits + 1] = (isYards and string.format(L["%d yd"], d) or string.format(L["%.1f off"], d)) .. (dir and (" " .. L[dir]) or "")
    elseif st.x and env.map then
        local tl = G.TravelLine(st, env)
        if tl then bits[#bits + 1] = tl elseif G.MapOf(st) and env.map ~= G.MapOf(st) then bits[#bits + 1] = L["other zone"] end
    end
    local line = table.concat(bits, "  |  ")
    if st.hint then line = line .. "\n" .. L["Hint"] .. ": " .. st.hint end
    return line
end
G.InfoText = infoText

function G.Refresh()
    local w = G.win
    if not w or not w:IsShown() then return end
    local a = G.Active()
    w.title:SetText(a and a.title or L["Guide"])
    w.info:SetText(infoText())
    local items = {}
    if G.mode == "history" then
        for k, g in ipairs(G.History()) do items[k] = { text = string.format("%d. %s (%d/%d)%s", k, g.title, g.i, #g.steps, g.done and " - done" or ""), pick = k } end
    elseif a then
        for i, st in ipairs(a.steps) do items[i] = { text = rowText(i, st, a.i), pick = i } end
    end
    for i, it in ipairs(items) do
        local r = w.rows[i]
        if not r then
            r = _G.CreateFrame("Button", nil, w.child)
            r:SetHeight(ROW_H); r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H); r:SetPoint("RIGHT", 0, 0)
            r.fs = r:CreateFontString(nil, "OVERLAY", "TorporBody"); r.fs:SetPoint("LEFT", 6, 0); r.fs:SetPoint("RIGHT", -6, 0)
            r.fs:SetJustifyH("LEFT"); r.fs:SetWordWrap(false)
            r:SetScript("OnClick", function(self)
                if G.mode == "history" then G.Resume(self.pick); G.mode = "steps"; G.Refresh() else G.Goto(self.pick) end
            end)
            w.rows[i] = r
        end
        r.pick = it.pick; r.fs:SetText(it.text); r:Show()
    end
    for i = #items + 1, #w.rows do w.rows[i]:Hide() end
    w.child:SetHeight(math.max(ROW_H, #items * ROW_H))
    w.empty:SetText(#items == 0 and (G.mode == "history" and L["No earlier guides yet."] or L["No guide running. Paste a guide string with /tsim import, or ask John."]) or "")
    local pick = #items == 0 and G.mode ~= "history" -- F293: no guide -> start a Torpor guide here
    w.tlabel:SetShown(pick)
    for _, b in ipairs(w.torpor) do b:SetShown(pick) end
    pc(w.back.SetEnabled, w.back, a ~= nil and a.i > 1); pc(w.next.SetEnabled, w.next, a ~= nil)
end

function G.Window()
    if G.win then return G.win end
    local CF = _G.CreateFrame
    if type(CF) ~= "function" or not TH then return nil end
    local ok, f = pcall(function()
        local f = TH.Panel(_G.UIParent, TH.C.bg, TH.C.border)
        f:SetSize(380, 340); f:SetPoint("CENTER", _G.UIParent, "CENTER", 260, 0)
        f:SetFrameStrata("DIALOG"); f:SetClampedToScreen(true); f:SetMovable(true); f:EnableMouse(true)
        f:RegisterForDrag("LeftButton"); f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        if ns.Arrange then ns.Arrange.Attach("guide", f) end -- F216: arrange mode places it
        TH.Accent(f, "LEFT", 3)
        f.title = TH.Heading(f, L["Guide"], 14); f.title:SetPoint("TOPLEFT", 14, -10); f.title:SetPoint("RIGHT", -34, 0)
        local close = TH.Button(f, "X", 22, function() f:Hide() end, false, 20); close:SetPoint("TOPRIGHT", -6, -6)
        close.tip = L["Close (Esc)"]
        f.info = TH.Text(f, "", TH.C.text, true); f.info:SetPoint("TOPLEFT", 14, -34); f.info:SetPoint("RIGHT", -12, 0); f.info:SetWordWrap(true)
        local sf = CF("ScrollFrame", "TorporSimGuideScroll", f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 12, -68); sf:SetPoint("BOTTOMRIGHT", -30, 40)
        f.child = CF("Frame", nil, sf); f.child:SetSize(318, ROW_H); sf:SetScrollChild(f.child)
        f.rows = {}
        f.empty = TH.Text(f, "", TH.C.muted); f.empty:SetPoint("TOPLEFT", 14, -76); f.empty:SetPoint("RIGHT", -14, 0)
        f.tlabel = TH.Text(f, L["Or follow a Torpor levelling guide; it picks up from your quest log, else your level (guild data):"], TH.C.text, true)
        f.tlabel:SetPoint("TOPLEFT", 14, -120); f.tlabel:SetPoint("RIGHT", -14, 0); f.tlabel:SetWordWrap(true)
        f.torpor = {}
        local TIPS = { adventure = L["Quests, dungeons and the story of each zone"], speedrun = L["The fastest way to 60"],
            hardcore = L["Safe pulls, escape routes and danger warnings on the map"] }
        for k, which in ipairs(G.TORPOR) do
            local b = TH.Button(f, L[which:sub(1, 1):upper() .. which:sub(2)], 104, function()
                local ok, msg = G.TorporStart(which)
                if not ok then say(msg) end
            end, k == 1)
            b:SetPoint("TOPLEFT", 14 + (k - 1) * 112, -158)
            b.tip = TIPS[which]
            f.torpor[k] = b
        end
        f.back = TH.Button(f, L["Back"], 60, function() G.Back() end); f.back:SetPoint("BOTTOMLEFT", 12, 10)
        f.next = TH.Button(f, L["Next"], 60, function() G.Next() end, true); f.next:SetPoint("LEFT", f.back, "RIGHT", 6, 0)
        f.pin = TH.Button(f, L["Pin"], 44, function() if not G.Pin() then say(L["No waypoint for this step"]) end end); f.pin:SetPoint("LEFT", f.next, "RIGHT", 6, 0)
        f.pin.tip = L["Set the map pin for this step again"]
        f.hist = TH.Button(f, L["History"], 64, function() G.mode = G.mode == "history" and "steps" or "history"; G.Refresh() end); f.hist:SetPoint("LEFT", f.pin, "RIGHT", 6, 0)
        f.tour = TH.Button(f, L["Tour"], 48, function()
            local env = G.Env({})
            local ok, msg = G.TourStart(G.Tour(G.TourStops(), { map = env.map, x = env.x, y = env.y }))
            say(msg)
        end); f.tour:SetPoint("LEFT", f.hist, "RIGHT", 6, 0)
        f.tour.tip = L["Reorder the pickups and hand-ins left in this guide into the shortest walk"]
        f.stop = TH.Button(f, L["End"], 44, function() G.Clear() end); f.stop:SetPoint("BOTTOMRIGHT", -12, 10)
        f.stop.tip = L["Stop this guide (it stays in the history)"]
        f:SetScript("OnShow", function() TH.FadeIn(f, ns.Settings and ns.Settings.Get("reduceMotion")); G.Refresh() end)
        f:Hide()
        TH.EscClose(f) -- F221: Esc closes it (not UISpecialFrames: taint)
        return f
    end)
    if not ok or not f then return nil end
    G.win = f
    return f
end

-- out of combat only: frames are created then; in combat the window waits for PLAYER_REGEN_ENABLED
function G.Open()
    if inCombat() and not G.win then G.openAfter = true; return end
    local w = G.Window()
    if not w then return end
    G.mode = "steps"
    w:Show(); G.Refresh()
end
function G.Toggle() if G.win and G.win:IsShown() then G.win:Hide() else G.Open() end end

function G.Command(arg)
    arg = (arg or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local w = arg:lower()
    if w == "" then return G.Open() end
    if w == "next" then return G.Next() elseif w == "back" then return G.Back() elseif w == "clear" or w == "end" then return G.Clear() end
    if w == "tour" then
        local env = G.Env({})
        local ok, msg = G.TourStart(G.Tour(G.TourStops(), { map = env.map, x = env.x, y = env.y }))
        say(msg)
        return ok
    end
    if w == "history" then G.Open(); G.mode = "history"; return G.Refresh() end
    if w == "rejoin" or w:match("^rejoin%s") then
        local ok, msg = G.TorporRejoin(w:match("^rejoin%s+(%a+)"))
        say(msg)
        return ok
    end
    if w == "torpor" or w:match("^torpor%s") then
        local ok, msg = G.TorporStart(w:match("^torpor%s+(%a+)"))
        say(msg)
        return ok
    end
    local ok, msg = G.Import(arg)
    say(msg)
    return ok
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "QUEST_WATCH_UPDATE",
            "UNIT_QUEST_LOG_CHANGED", "BAG_UPDATE", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }) do pcall(f.RegisterEvent, f, e) end
        local guard = ns.Guard or function(_, fn) return fn end
        f:SetScript("OnEvent", guard("Guide.OnEvent", function(_, e, a, b)
            if e == "PLAYER_REGEN_ENABLED" and G.openAfter then G.openAfter = nil; G.Open() end
            G.OnEvent(e, a, b)
        end))
        G.frame = f
    end)
end

return G
