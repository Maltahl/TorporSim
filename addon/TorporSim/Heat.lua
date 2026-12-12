-- TorporSim 4.20 (F385): kill heat map, your own kills only. Where you looted a kill is kept as a count in a 100x100 grid cell per map
-- (TorporSimDB.farmHeat[uiMapID][cell] = n, and per mob farmHeat.m[mob][uiMapID][cell] = n, cap 4000 cells per map, the lowest dropped).
-- The layer draws translucent squares on the world map (current map) and the minimap (cells in view), coloured by count, and is OFF
-- by default (setting heatMap; filter: all mobs or one mob). It stays on this machine: nothing here is sent anywhere.
-- John tools: heat.show (action), heat.cells (read). Forever API: C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition (positions can be
-- secret in instances: skipped, never guessed).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local H = {}
ns.Heat = H

H.GRID, H.CAP, H.MOB_CAP, H.MOB_CELL_CAP = 100, 4000, 200, 500 -- grid, cells per map, mobs kept, cells per mob and map
H.DRAW_MAX = 300 -- cells drawn per view (the busiest): a map may hold 4000, a frame each would hitch
local function num(v) if type(v) ~= "number" or v ~= v then return nil end return v end
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
local function store()
    local d = adb()
    if type(d.farmHeat) ~= "table" then d.farmHeat = {} end
    if type(d.farmHeat.m) ~= "table" then d.farmHeat.m = {} end
    return d.farmHeat
end

-- map position (0..1) -> cx, cy (0..99) | nil when off the map
function H.Cell(x, y)
    x, y = num(x), num(y)
    if not x or not y or x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    local g = H.GRID
    return math.min(g - 1, math.floor(x * g)), math.min(g - 1, math.floor(y * g))
end
local function key(cx, cy) return cy * H.GRID + cx end

local function trim(cells, keep, cap)
    cap = cap or H.CAP
    local n = 0
    for _ in pairs(cells) do n = n + 1 end
    while n > cap do
        local lk, lv
        for k, v in pairs(cells) do if k ~= keep and (not lv or v < lv or (v == lv and k < lk)) then lk, lv = k, v end end
        if not lk then break end
        cells[lk] = nil; n = n - 1
    end
end

-- one kill of `mob` on map at (x, y) -> true when stored
function H.Record(mob, map, x, y)
    map = num(map)
    local cx, cy = H.Cell(x, y)
    if not map or not cx then return false end
    local k, f = key(cx, cy), store()
    f[map] = type(f[map]) == "table" and f[map] or {}
    f[map][k] = (f[map][k] or 0) + 1; trim(f[map], k)
    if type(mob) == "string" and mob ~= "" then
        f.m[mob] = type(f.m[mob]) == "table" and f.m[mob] or {}
        local t = f.m[mob]; t[map] = type(t[map]) == "table" and t[map] or {}
        t[map][k] = (t[map][k] or 0) + 1; trim(t[map], k, H.MOB_CELL_CAP)
        local n = 0
        for _ in pairs(f.m) do n = n + 1 end
        if n > H.MOB_CAP then -- keep the mobs with the most kills
            local lm, lt
            for name, mm in pairs(f.m) do
                local tot = 0
                for _, c in pairs(mm) do for _, v in pairs(c) do tot = tot + v end end
                if name ~= mob and (not lt or tot < lt) then lm, lt = name, tot end
            end
            f.m[lm] = nil
        end
    end
    return true
end

local function secret(v) local S = ns.Secrets; return S and S.IsSecret and S.IsSecret(v) or false end
-- the player's own position now -> map, x, y | nil
function H.Here()
    local C = _G.C_Map
    if not (C and type(C.GetBestMapForUnit) == "function" and type(C.GetPlayerMapPosition) == "function") then return nil end
    local ok, map = pcall(C.GetBestMapForUnit, "player")
    if not ok or secret(map) or not num(map) then return nil end
    local ok2, p = pcall(C.GetPlayerMapPosition, map, "player")
    if not ok2 or type(p) ~= "table" or secret(p) then return nil end
    local x, y = p.x, p.y
    if (not x or not y) and type(p.GetXY) == "function" then local ok3, a, b = pcall(p.GetXY, p); if ok3 then x, y = a, b end end
    if secret(x) or secret(y) or not num(x) or not num(y) then return nil end
    return map, x, y
end
function H.RecordHere(mob)
    local map, x, y = H.Here()
    if not map then return false end
    return H.Record(mob, map, x, y)
end

-- cells of a map (filtered to one mob when given) -> { { cx, cy, n, a } } with a = 0.2..0.8 by count against the busiest cell
function H.Cells(map, mob)
    local src
    if mob and mob ~= "" then
        local m = store().m[mob]; src = m and m[map]
    else src = store()[map] end
    local out, top = {}, 0
    for k, n in pairs(type(src) == "table" and src or {}) do
        out[#out + 1] = { cx = k % H.GRID, cy = math.floor(k / H.GRID), n = n }
        if n > top then top = n end
    end
    for _, c in ipairs(out) do c.a = top > 0 and (0.2 + 0.6 * c.n / top) or 0.2 end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return (a.cy * H.GRID + a.cx) < (b.cy * H.GRID + b.cx) end)
    return out
end

function H.Filter() local m = adb().heatMob; return type(m) == "string" and m ~= "" and m or nil end
function H.SetFilter(mob) adb().heatMob = (type(mob) == "string" and mob ~= "") and mob or nil; H.Refresh() end
function H.On() local S = ns.Settings; return S and S.Get and S.Get("heatMap") == true end
function H.SetOn(on) local S = ns.Settings; if S and S.Set then S.Set("heatMap", on and true or false) end; H.Refresh() end

---------------------------------------------------------------- drawing (world map canvas, minimap)
local worldCells, miniCells = {}, {}
local function cell(pool, i, parent)
    local f = pool[i]
    if not f then
        f = _G.CreateFrame("Frame", nil, parent)
        f.tex = f:CreateTexture(nil, "ARTWORK"); f.tex:SetAllPoints()
        pool[i] = f
    end
    if f:GetParent() ~= parent then f:SetParent(parent) end
    return f
end
local function paint(f, c)
    -- pale yellow (few) to red (many); the alpha carries the count too
    local t = (c.a - 0.2) / 0.6
    f.tex:SetColorTexture(1, 0.85 - 0.7 * t, 0.1, c.a * 0.6)
end

function H.RefreshWorld()
    for _, f in ipairs(worldCells) do f:Hide() end
    if not (H.On() and _G.CreateFrame) then return end
    local WM = ns.MapHost and ns.MapHost() or _G.WorldMapFrame
    if not WM then return end
    local canvas = (type(WM.GetCanvas) == "function" and WM:GetCanvas()) or (WM.ScrollContainer and WM.ScrollContainer.Child)
    local cur = type(WM.GetMapID) == "function" and WM:GetMapID() or nil
    if not (canvas and cur) then return end
    local w, h = tonumber(canvas:GetWidth()) or 0, tonumber(canvas:GetHeight()) or 0
    if w <= 0 or h <= 0 then return end
    local cw, ch = w / H.GRID, h / H.GRID
    for i, c in ipairs(H.Cells(cur, H.Filter())) do
        if i > H.DRAW_MAX then break end
        local f = cell(worldCells, i, canvas)
        f:SetFrameLevel((canvas:GetFrameLevel() or 1) + 10)
        f:SetSize(cw, ch); f:ClearAllPoints(); f:SetPoint("TOPLEFT", canvas, "TOPLEFT", c.cx * cw, -c.cy * ch)
        paint(f, c); f:Show()
    end
end

-- minimap: yards of a cell from the player via Marks' world maths (Marks.Rel / MinimapXY, its zoom table)
-- force = true redraws even when the player has not moved (filter/toggle changes); the ticker does not force
local lastMini
function H.RefreshMini(force)
    local function hideAll() for _, f in ipairs(miniCells) do f:Hide() end end
    local M, C, mm = ns.Marks, _G.C_Map, _G.Minimap
    if not (H.On() and M and mm and C and _G.CreateFrame and type(C.GetWorldPosFromMapPos) == "function" and type(_G.CreateVector2D) == "function") then lastMini = nil; hideAll(); return end
    local isInst = _G.IsInInstance
    if type(isInst) == "function" then local ok, v = pcall(isInst); if ok and v then lastMini = nil; hideAll(); return end end
    local map, px, py = H.Here()
    if not map then lastMini = nil; hideAll(); return end
    local zoom0 = type(mm.GetZoom) == "function" and tonumber(mm:GetZoom()) or 0
    local sig = table.concat({ map, px, py, zoom0, tostring(H.Filter()), tostring(_G.GetCVar and _G.GetCVar("rotateMinimap")) }, "|")
    if not force and sig == lastMini then return end -- not moved since the last tick
    lastMini = sig
    hideAll()
    local function wp(x, y) local ok, _, v = pcall(C.GetWorldPosFromMapPos, map, _G.CreateVector2D(x, y)); if ok and type(v) == "table" then return v end end
    local P, E, S = wp(px, py), wp(px + 0.01, py), wp(px, py + 0.01)
    if not (P and E and S) then return end
    local zoom = type(mm.GetZoom) == "function" and tonumber(mm:GetZoom()) or 0
    local yards = M.MINIMAP_YARDS[zoom] or M.MINIMAP_YARDS[0]
    local radius = (tonumber(mm:GetWidth()) or 140) / 2
    local rot = (_G.GetCVar and _G.GetCVar("rotateMinimap") == "1" and type(_G.GetPlayerFacing) == "function") and select(2, pcall(_G.GetPlayerFacing)) or nil
    local px_per_yard = radius / (yards / 2)
    local n = 0
    -- yards per grid cell east/south (P to E and P to S are one map percent = one cell); cells outside the view box are skipped
    local cyE = math.sqrt((E.x - P.x) ^ 2 + (E.y - P.y) ^ 2)
    local cyS = math.sqrt((S.x - P.x) ^ 2 + (S.y - P.y) ^ 2)
    if cyE == 0 or cyS == 0 then return end
    local pcx, pcy = px * H.GRID, py * H.GRID
    local boxX, boxY = yards / 2 / cyE + 1.5, yards / 2 / cyS + 1.5
    for _, c in ipairs(H.Cells(map, H.Filter())) do
        if n >= H.DRAW_MAX then break end
        local T = math.abs(c.cx + 0.5 - pcx) <= boxX and math.abs(c.cy + 0.5 - pcy) <= boxY
            and wp((c.cx + 0.5) / H.GRID, (c.cy + 0.5) / H.GRID) or nil
        local e, s
        if T then e, s = M.Rel(P, E, S, T) end -- (`T and f()` would keep only the first value)
        if e then
            -- Rel measures per 0.01 map units but the unit vectors are all it uses, so yards stand
            local ox, oy, inside = M.MinimapXY(e, s, yards, radius, tonumber(rot))
            if inside then
                n = n + 1
                local f = cell(miniCells, n, mm)
                local side = math.max(3, math.min(10, px_per_yard * 20)) -- a cell is about 1% of the map
                f:SetSize(side, side); f:ClearAllPoints(); f:SetPoint("CENTER", mm, "CENTER", ox, oy)
                paint(f, c); f:Show()
            end
        end
    end
end

function H.Refresh() H.RefreshWorld(); H.RefreshMini(true) end

---------------------------------------------------------------- wiring
local function hook()
    local WM = _G.WorldMapFrame
    if H.hooked or not WM then return end
    H.hooked = true
    local G = ns.Guard or function(_, fn) return fn end
    local fn = G("Heat.World", function() H.RefreshWorld() end)
    if type(_G.hooksecurefunc) == "function" and type(WM.OnMapChanged) == "function" then pcall(_G.hooksecurefunc, WM, "OnMapChanged", fn) end
    if type(WM.HookScript) == "function" then pcall(WM.HookScript, WM, "OnShow", fn) end
end
-- the minimap follows the player: a slow ticker, only while the layer is on
local acc = 0
local function tick(_, dt)
    acc = acc + (tonumber(dt) or 0)
    if acc < 0.5 then return end
    acc = 0
    if H.On() then H.RefreshMini() elseif H.miniShown then H.RefreshMini() end
    H.miniShown = H.On()
end
if _G.CreateFrame and _G.TorporSimHeatTest ~= false then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and type(f.RegisterEvent) == "function" then
        f:RegisterEvent("PLAYER_ENTERING_WORLD"); f:RegisterEvent("ADDON_LOADED")
        f:SetScript("OnEvent", function() hook(); H.Refresh() end)
        f:SetScript("OnUpdate", (ns.Guard or function(_, fn) return fn end)("Heat.Update", tick))
    end
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("heat.show", { kind = "action", desc = "Show or hide your own kill heat map on the world map and minimap, optionally for one mob",
        args = { on = { type = "boolean", req = true }, mob = { type = "string", max = 60 } },
        run = function(a)
            if a.mob ~= nil then H.SetFilter(a.mob) end
            H.SetOn(a.on)
            return { on = H.On(), mob = H.Filter() }
        end })
    Tools.Register("heat.cells", { kind = "read", desc = "Your busiest kill cells on a map (100x100 grid; cx, cy, kills), optionally for one mob",
        args = { map = { type = "id", req = true }, mob = { type = "string", max = 60 } },
        returns = "{ total, cells = { { cx, cy, n } } } (top 10)",
        run = function(a)
            local all, top = H.Cells(a.map, a.mob), {}
            local total = 0
            for i, c in ipairs(all) do total = total + c.n; if i <= 10 then top[i] = { cx = c.cx, cy = c.cy, n = c.n } end end
            return { total = total, cells = top }
        end })
end
return H
