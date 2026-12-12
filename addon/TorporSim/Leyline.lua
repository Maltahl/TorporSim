-- TorporSim: F167 Skyborne ley line / convergence spots as map pins (spec naowh-map-and-town.md, "Skyborne spots"; clean room).
-- Spots = shipped list (L.SHIPPED, credit in L.CREDIT) plus spots this account found: after the racial cast, a NEW buff of at least 60 s
-- (not on the player before the cast) seen at +0.5 s, then up to 4 more looks 0.5 s apart, confirms the spot. A find within 40 yards
-- of a known spot is that spot. In combat nothing is read: the look waits for combat end (PLAYER_REGEN_ENABLED -> L.OnRegen).
-- Pins go through Marks.Set (L.Show); own finds stay in TorporSimDB (this account only, never sent anywhere). Aura reads skip secret values.
-- ponytail: hidden treasure map pins (HandyNotes half of F167) have no data here: no licence-checked source yet, see the evidence file.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = {}
ns.Leyline = L

L.SHIPPED = {} -- { map = uiMapID, x = percent, y = percent, wx, wy = world yards (computed at import), kind = "ley"|"conv", n = name }; empty until the data licence is checked
L.MAX = 200 -- own finds kept (oldest dropped)
L.RANGE, L.MIN_BUFF, L.FIRST, L.GAP, L.LOOKS = 40, 60, 0.5, 0.5, 5

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function now() return (_G.time or os.time)() end

local function store()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.leyline) ~= "table" then d.leyline = {} end
    if type(d.leyline.found) ~= "table" then d.leyline.found = {} end
    return d.leyline
end
function L.Found() return store().found end
-- one entry with only known fields and numeric coordinates, or nil
local function clean(s)
    if type(s) ~= "table" then return nil end
    local map, x, y = tonumber(s.map), tonumber(s.x), tonumber(s.y)
    if not (map and x and y) or type(s.x) ~= "number" or type(s.y) ~= "number" then return nil end
    return { map = map, x = x, y = y, wx = tonumber(s.wx), wy = tonumber(s.wy), kind = s.kind == "conv" and "conv" or "ley",
        n = type(s.n) == "string" and s.n:sub(1, 40) or nil, t = tonumber(s.t) }
end
-- keep only valid finds, newest L.MAX
function L.Prune()
    local d, out = store(), {}
    for _, s in ipairs(d.found) do local c = clean(s); if c then out[#out + 1] = c end end
    while #out > L.MAX do table.remove(out, 1) end
    d.found = out
end
function L.Spots()
    local out = {}
    for _, s in ipairs(L.SHIPPED) do out[#out + 1] = s end
    for _, s in ipairs(L.Found()) do local c = clean(s); if c then out[#out + 1] = c end end
    return out
end

-- index of the spot on the same map within L.RANGE yards of the world position (wx, wy), else nil
function L.Match(list, map, wx, wy)
    for i, s in ipairs(list or {}) do
        if s.map == map and s.wx and s.wy then
            local dx, dy = s.wx - wx, s.wy - wy
            if math.sqrt(dx * dx + dy * dy) <= L.RANGE then return i end
        end
    end
end

-- default readers; tests replace them. here() -> { map, x, y (percent), wx, wy } or nil
function L.readBuffs()
    local A, out = _G.C_UnitAuras, {}
    if not (A and A.GetAuraDataByIndex) then return out end
    for i = 1, 60 do
        local a = pc(A.GetAuraDataByIndex, "player", i, "HELPFUL")
        if type(a) ~= "table" then break end
        local id, dur = a.spellId, a.duration
        if not secret(id) and not secret(dur) and id then out[#out + 1] = { id = id, duration = tonumber(dur) or 0 } end
    end
    return out
end
function L.here()
    local C = _G.C_Map
    local map = C and pc(C.GetBestMapForUnit, "player")
    if type(map) ~= "number" then return nil end
    local p = pc(C.GetPlayerMapPosition, map, "player")
    local x, y = p and pc(p.GetXY, p)
    if not x then return nil end
    local _, w = pc(C.GetWorldPosFromMapPos, map, { x = x, y = y })
    local wx, wy = w and w.x, w and w.y
    if not wx then return nil end
    return { map = map, x = x * 100, y = y * 100, wx = wx, wy = wy }
end

local before, looks, waiting, gen = nil, 0, false, 0
local function ids(list) local t = {}; for _, b in ipairs(list) do t[b.id] = true end return t end

local function look(g)
    if g ~= gen then return end -- a newer cast took over
    looks = looks + 1
    if inCombat() then waiting = true; return end -- wait for combat end
    local old, confirmed = before or {}, false
    for _, b in ipairs(L.readBuffs()) do
        if not old[b.id] and b.duration >= L.MIN_BUFF then confirmed = true end
    end
    if confirmed then
        before = nil
        local h = L.here()
        if h and not L.Match(L.Spots(), h.map, h.wx, h.wy) then
            L.Found()[#L.Found() + 1] = { map = h.map, x = h.x, y = h.y, wx = h.wx, wy = h.wy, kind = "ley", t = now() }
            L.Prune()
        end
        return true
    end
    if looks < L.LOOKS and _G.C_Timer then _G.C_Timer.After(L.GAP, function() look(g) end) else before = nil end
end

-- the racial cast succeeded (UNIT_SPELLCAST_SUCCEEDED on the player's racial; which spell id is an open in-game question)
function L.OnCast()
    gen = gen + 1
    looks, waiting, before = 0, false, nil
    if inCombat() then return end -- no baseline in combat: a stale one would turn old buffs into finds
    before = ids(L.readBuffs())
    local g = gen
    if _G.C_Timer then _G.C_Timer.After(L.FIRST, function() look(g) end) end
end
function L.OnRegen()
    if not waiting then return end
    waiting = false
    if before and _G.C_Timer then
        looks = 0
        local g = gen
        _G.C_Timer.After(L.FIRST, function() look(g) end)
    end
end

-- Marks points for one map (percent coordinates)
function L.Points(map)
    local out = {}
    for _, s in ipairs(L.Spots()) do
        if s.map == map then out[#out + 1] = { map = s.map, x = s.x, y = s.y, kind = s.kind, label = s.n or (s.kind == "conv" and "Convergence" or "Ley line") } end
    end
    return out
end
function L.Show(map)
    local M, pts = ns.Marks, L.Points(map)
    if not M or #pts == 0 then return 0 end
    if type(M.points) == "table" then -- earlier leyline pins out (John's own marks stay)
        local keep = {}
        for _, p in ipairs(M.points) do if p.kind ~= "ley" and p.kind ~= "conv" then keep[#keep + 1] = p end end
        for i = #M.points, 1, -1 do M.points[i] = nil end
        for i, p in ipairs(keep) do M.points[i] = p end
    end
    return M.Set(pts, true, true) or 0
end

if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    pcall(fr.RegisterEvent, fr, "PLAYER_REGEN_ENABLED")
    fr:SetScript("OnEvent", function() pcall(L.OnRegen) end)
end
