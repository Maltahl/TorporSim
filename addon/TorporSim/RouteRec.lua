-- TorporSim F422 (addon side): dungeon route recorder. Consent "routes" (Consent.lua, off by default); recording and upload both need it.
-- While in a dungeon (instance type "party") it records, per visit: the floor (uiMapID m + subzone z) as it changes, the map position
-- where the client gives one (C_Map.GetPlayerMapPosition under pcall; nil inside instances, then floor + subzone only), boss kills in
-- order with seconds since entry (ENCOUNTER_END success), floor-change points (the last position before the floor id changed), clicks on
-- interactable objects (name + spot) and rares of the instance "seen" / "unseen" (not seen this lockout). No chat, no player names, no
-- GUIDs (npc id only). Stored in TorporSimDB.routerec.runs (bounded). Upload seam as Trail's: TorporSync reads SavedVariables; Stage()
-- writes the de-personalised payload to routerec.upload only with consent and a confirmed guild, and removes it otherwise.
-- Server merge (median spot, >= 2 runs, verified-by-runs N) and the site badge are not here. Excluded raids are never recorded.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local R = {}
ns.RouteRec = R

R.MAX_RUNS, R.MAX_FLOORS, R.MAX_LINKS, R.MAX_BOSSES, R.MAX_CLICKS, R.MAX_RARES = 30, 40, 40, 30, 100, 40
local STEP = 3
-- the raids not on Forever (tools/build-dungeon-floors.mjs EXCLUDED_UNCONFIRMED): never recorded (by name and by instance id)
local EXCLUDED = { ["molten core"] = true, ["blackwing lair"] = true, ["zul'gurub"] = true, ["ruins of ahn'qiraj"] = true, ["temple of ahn'qiraj"] = true, ["naxxramas"] = true } -- excluded-raid filter
local EXCLUDED_ID = { [409] = true, [469] = true, [309] = true, [509] = true, [531] = true, [533] = true }

local cur, lastPos -- the open run; the last position read on the current floor { m, x, y }

local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, f2, g, h = pcall(f, ...); if ok then return a, b, c, d, e, f2, g, h end end
local function on() return ns.Consent and ns.Consent.Get and ns.Consent.Get("routes") == true end
local function guildOk() return pc(_G.IsInGuild) == true and type(pc(_G.GetGuildInfo, "player")) == "string" end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.routerec) ~= "table" then d.routerec = {} end
    if type(d.routerec.runs) ~= "table" then d.routerec.runs = {} end
    return d.routerec
end
function R.Runs() return db().runs end
function R.Current() return cur end

-- a dungeon we may record: name, id (nil for none / pvp / raid / excluded)
local function where()
    local inside, ty = pc(_G.IsInInstance)
    if not inside or ty ~= "party" then return nil end
    local name, _, _, _, _, _, _, id = pc(_G.GetInstanceInfo)
    if type(name) ~= "string" or ns.IsSecret(name) or name == "" then return nil end
    if EXCLUDED[name:lower()] or EXCLUDED_ID[id or 0] then return nil end
    return name, id
end

local function readPos(map)
    local C = _G.C_Map
    local p = C and type(C.GetPlayerMapPosition) == "function" and pc(C.GetPlayerMapPosition, map, "player")
    if type(p) ~= "table" or type(p.GetXY) ~= "function" then return nil end
    local ok, x, y = pcall(p.GetXY, p)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or (x == 0 and y == 0) then return nil end
    return math.floor(x * 10000 + 0.5), math.floor(y * 10000 + 0.5)
end
local function floorNow()
    local C = _G.C_Map
    local m = C and type(C.GetBestMapForUnit) == "function" and pc(C.GetBestMapForUnit, "player")
    if type(m) ~= "number" then return nil end
    local z = pc(_G.GetSubZoneText)
    return m, (type(z) == "string" and not ns.IsSecret(z)) and z:sub(1, 60) or ""
end

local function trimRuns()
    local runs = db().runs
    while #runs > R.MAX_RUNS do table.remove(runs, 1) end
end

R.RESUME = 7200 -- seconds an open run may sit idle and still be resumed after a reload / crash
local function touch() if cur then cur.la = now() end end
-- an open last run that is not the current one: close it as incomplete (inc) when too old to resume
local function closeStale()
    local runs = db().runs
    local last = runs[#runs]
    if last and not last.e and last ~= cur and now() - (last.la or last.s or 0) > R.RESUME then last.e, last.inc = last.la or last.s, true end
end

local function begin(name, id)
    local runs = db().runs
    local lastRun = runs[#runs]
    if lastRun and not lastRun.e then
        if lastRun.name == name:sub(1, 60) and lastRun.id == id and now() - (lastRun.la or lastRun.s or 0) <= R.RESUME then
            cur, lastPos = lastRun, nil; return -- /reload inside the dungeon: resume
        end
        lastRun.e, lastRun.inc = lastRun.la or lastRun.s, true -- another visit or a stale one: closed, incomplete
    end
    cur = { name = name:sub(1, 60), id = id, s = now(), la = now(), floors = {}, links = {}, bosses = {}, clicks = {}, rares = {} }
    lastPos = nil
    runs[#runs + 1] = cur
    trimRuns()
end

function R.Leave()
    if cur then
        cur.e = now()
        local list = ns.Rares and ns.Rares.Zone and ns.Rares.Zone(cur.name) or {}
        local n = 0
        for _ in pairs(cur.rares) do n = n + 1 end
        for _, x in ipairs(list) do
            if n >= R.MAX_RARES then break end
            if type(x) == "table" and x.id and cur.rares[x.id] == nil then cur.rares[x.id] = "unseen"; n = n + 1 end -- not seen this lockout
        end
    end
    cur, lastPos = nil, nil
end

-- one look: open / switch the run, note the floor, the floor-change point, the position
local sample
function R.Sample() local ok = pcall(sample); return ok end
function sample()
    if not on() then if cur then R.Leave() end return end
    if not cur then closeStale() end
    local name, id = where()
    if not name then if cur then R.Leave() end return end
    if cur and (cur.name ~= name or cur.id ~= id) then R.Leave() end
    if not cur then begin(name, id) end
    touch()
    local m, z = floorNow()
    if not m then return end
    local x, y = readPos(m)
    local last = cur.floors[#cur.floors]
    if not last or last.m ~= m then
        if last and #cur.links < R.MAX_LINKS then
            cur.links[#cur.links + 1] = { a = last.m, b = m, x = lastPos and lastPos.x or nil, y = lastPos and lastPos.y or nil, t = now() - cur.s }
        end
        if #cur.floors < R.MAX_FLOORS then cur.floors[#cur.floors + 1] = { m = m, z = z, t = now() - cur.s } end
    elseif last.z ~= z and #cur.floors < R.MAX_FLOORS then
        cur.floors[#cur.floors + 1] = { m = m, z = z, t = now() - cur.s } -- same floor, new subzone
    end
    if x then lastPos = { m = m, x = x, y = y } elseif lastPos and lastPos.m ~= m then lastPos = nil end
end

local function spot()
    local m = floorNow()
    local x, y
    if m then x, y = readPos(m) end
    return m, x, y
end

function R.OnBossKill(name)
    if not (on() and cur) or #cur.bosses >= R.MAX_BOSSES or type(name) ~= "string" or ns.IsSecret(name) then return end
    local m, x, y = spot()
    cur.bosses[#cur.bosses + 1] = { n = name:sub(1, 60), k = #cur.bosses + 1, t = now() - cur.s, m = m, x = x, y = y }
end

-- a click on an interactable object (isUnit: the mouseover was a unit, which is never recorded)
function R.OnClick(name, isUnit)
    if not (on() and cur) or isUnit or type(name) ~= "string" or ns.IsSecret(name) or name == "" then return end
    if name:find("^Corpse of") or name:find("-", 1, true) then return end -- a corpse or a player-realm name, never an object
    local m, x, y = spot()
    for _, c in ipairs(cur.clicks) do if c.n == name:sub(1, 60) and c.m == m and c.x == x and c.y == y then return end end
    if #cur.clicks >= R.MAX_CLICKS then return end
    cur.clicks[#cur.clicks + 1] = { n = name:sub(1, 60), m = m, x = x, y = y, t = now() - cur.s }
end

-- a rare creature seen (only a "Creature-..." guid counts; the npc id is kept, nothing else of the guid)
function R.OnSighting(guid, class)
    if not (on() and cur) or type(guid) ~= "string" or ns.IsSecret(guid) or (class ~= "rare" and class ~= "rareelite") then return end
    local npc = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    npc = tonumber(npc)
    if npc then
        local n = 0
        for _ in pairs(cur.rares) do n = n + 1 end
        if cur.rares[npc] or n < R.MAX_RARES then cur.rares[npc] = "seen" end
    end
end

---------------------------------------------------------------- upload payload (guild lane, opt-in)
local function clean(run)
    local o = { n = run.name, i = run.id, s = run.s, e = run.e, f = {}, l = {}, b = {}, c = {}, r = {} }
    for _, f in ipairs(run.floors) do o.f[#o.f + 1] = { m = f.m, z = f.z, t = f.t } end
    for _, l in ipairs(run.links) do o.l[#o.l + 1] = { a = l.a, b = l.b, x = l.x, y = l.y, t = l.t } end
    for _, b in ipairs(run.bosses) do o.b[#o.b + 1] = { n = b.n, k = b.k, t = b.t, m = b.m, x = b.x, y = b.y } end
    for _, c in ipairs(run.clicks) do o.c[#o.c + 1] = { n = c.n, m = c.m, x = c.x, y = c.y } end
    for npc, v in pairs(run.rares) do o.r[#o.r + 1] = { id = npc, v = v } end
    table.sort(o.r, function(a, b) return a.id < b.id end)
    return o
end
-- finished runs only; -> { v = 1, runs = {...} } | nil, why
function R.Payload()
    if not on() then return nil, "no consent" end
    if not guildOk() then return nil, "no guild" end
    local out = { v = 1, runs = {} }
    for _, run in ipairs(db().runs) do
        if run.e and not run.inc and run.e > run.s and not EXCLUDED[tostring(run.name):lower()] then out.runs[#out.runs + 1] = clean(run) end
    end
    return out
end
-- what TorporSync reads from SavedVariables; removed when consent or the guild is gone
function R.Stage()
    local d = db()
    if not on() then R.Scrub() end
    local p = R.Payload()
    d.upload = p or nil
    return p ~= nil
end

function R.Status()
    local n = #db().runs
    return { on = on(), recording = cur and cur.name or nil, runs = n, guild = guildOk() }
end

-- consent revoked: nothing kept, nothing staged (not only at logout)
function R.Scrub()
    if on() then return end
    cur, lastPos = nil, nil
    local d = db()
    d.runs, d.upload = {}, nil
end
if ns.On then ns.On("CONSENT", R.Scrub) end

function R.Command(arg)
    arg = (arg or ""):lower():match("^%s*(%a*)")
    if ns.Consent and (arg == "on" or arg == "off") then ns.Consent.Set("routes", arg == "on") end
    local s = R.Status()
    print(string.format("TorporSim route recorder: %s; %d runs kept (/tsim routes on|off)", s.on and "on" or "off", s.runs))
end

local H = {
    PLAYER_ENTERING_WORLD = function() R.Sample() end,
    ZONE_CHANGED = function() R.Sample() end,
    ZONE_CHANGED_INDOORS = function() R.Sample() end,
    ZONE_CHANGED_NEW_AREA = function() R.Sample() end,
    ENCOUNTER_END = function(_, name, _, _, success) if success == 1 then R.Sample(); R.OnBossKill(name) end end,
    PLAYER_LOGOUT = function() R.Stage() end -- also fires on /reload: the open run stays open; it closes on leaving the dungeon, or as incomplete when stale (RESUME)
}
function R.OnEvent(event, ...) local h = H[event]; if h then pcall(h, ...) end end -- Sample is itself pcall'd

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for e in pairs(H) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) R.OnEvent(e, ...) end)
        local acc = 0
        f:SetScript("OnUpdate", function(_, dt)
            acc = acc + (tonumber(dt) or 0)
            if acc >= STEP then acc = 0; if on() or cur then R.Sample() end end
        end)
        -- object clicks: the tooltip name of a non-unit mouseover on a right click in the world (Forever API question: see evidence)
        local W = _G.WorldFrame
        if W and W.HookScript then
            W:HookScript("OnMouseUp", function(_, button)
                if button ~= "RightButton" or not cur then return end
                local tt = _G.GameTooltip
                local isUnit = (pc(_G.UnitExists, "mouseover") or (tt and pc(tt.GetUnit, tt))) and true or false -- a unit tooltip may be stale
                local line = tt and pc(tt.IsShown, tt) and _G.GameTooltipTextLeft1
                local txt = line and pc(line.GetText, line)
                if type(txt) == "string" and not ns.IsSecret(txt) then R.OnClick(txt, isUnit) end
            end)
        end
        R.frame = f
    end)
end

---------------------------------------------------------------- John tool (F300): read-only status
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("routes.status", { kind = "read", desc = "Whether the dungeon route recorder is on, the dungeon being recorded and how many runs are kept (never positions or names)",
        args = {}, returns = "{ on, recording, runs, guild }",
        run = function() return R.Status() end })
end

return R
