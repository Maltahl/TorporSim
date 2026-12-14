-- TorporSim: our world map window replaces WorldMapFrame (F308). The continent view is stitched from the zone art layers (each zone's
-- C_Map art tiles drawn inside its rect on the continent, over the continent's own art); mouse wheel zooms at the cursor, drag pans,
-- left-click goes into the zone under the cursor, right-click goes up. Our layers draw on our canvas while it is open: ns.MapHost()
-- is what MapLayer (F253 town pins, F254 zone level), Marks (pins, F293 guide markers) and Way (route badges) draw on.
-- Swap (F306) "hide" mode: Blizzard's map is hidden from its own OnShow hook, out of combat only; in combat the game's map opens as
-- usual. Settings > Windows "Use Blizzard's world map" and the switch button give theirs back. We never call SetMapID on theirs
-- (quest/waypoint code there is secure); we follow it instead (OnMapChanged post-hook), so C_Map.OpenWorldMap and quest links land
-- on ours. SetUserWaypoint stays Blizzard's (Pin.lua).
-- ponytail: stitched zone rects overlap where a zone's art shows its neighbours (later zones paint over earlier ones); per-zone
-- masks (exploration overlays) if the probe shows ugly seams on Forever.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local MP = {}
ns.Map = MP

MP.VW, MP.VH, MP.ZOOM_MAX = 1002, 668, 8 -- stepless wheel zoom, whole-Azeroth to street level (P3A.2)
local function pc(f, ...) if type(f) ~= "function" then return false end return pcall(f, ...) end
local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function now() local f = _G.GetTime; return type(f) == "function" and f() or 0 end
local layoutOverlays -- forward-declared: this file is otherwise fully MP-namespaced (review r1 nit 6)
local function info(id) local C = _G.C_Map; if not (id and C and C.GetMapInfo) then return nil end local ok, i = pcall(C.GetMapInfo, id); return ok and type(i) == "table" and i or nil end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.worldMap) ~= "table" then _G.TorporSimDB.worldMap = {} end
    return _G.TorporSimDB.worldMap
end

---------------------------------------------------------------- pure maths
-- art layer -> tiles as fractions of the layer, row-major like GetMapArtLayerTextures; edge tiles cut to the layer (u2, v2)
function MP.Tiles(l)
    local out = {}
    local lw, lh, tw, th = tonumber(l.layerWidth) or 0, tonumber(l.layerHeight) or 0, tonumber(l.tileWidth) or 0, tonumber(l.tileHeight) or 0
    if lw <= 0 or lh <= 0 or tw <= 0 or th <= 0 then return out end
    local cols, rows = math.ceil(lw / tw), math.ceil(lh / th)
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            local w, h = math.min(tw, lw - c * tw), math.min(th, lh - r * th)
            out[#out + 1] = { x = c * tw / lw, y = r * th / lh, w = w / lw, h = h / lh, u2 = w / tw, v2 = h / th }
        end
    end
    return out
end
-- pan (ox, oy) = canvas top-left in the viewport (<= 0): never past the canvas edge
function MP.Clamp(z, ox, oy, W, H)
    return math.max(W - W * z, math.min(0, ox)), math.max(H - H * z, math.min(0, oy))
end
-- zoom z -> z2 keeping the canvas point under the cursor (cx, cy from the viewport's top-left) where it is
function MP.ZoomAt(z, ox, oy, cx, cy, z2, W, H)
    local u, v = (cx - ox) / z, (cy - oy) / z
    return MP.Clamp(z2, cx - u * z2, cy - v * z2, W, H)
end

---------------------------------------------------------------- state + drawing
local win, canvas, view, title, hover1, hover2, arrow, ring
local pulseUntil = -1 -- locator ring pulses for a few seconds after opening the map or clicking Me (P3A.1)
local ME_ARROW = "Interface\\AddOns\\TorporSim\\Media\\map_me.tga"
local panel, prow, phead, pfoot
local PANEL_W, PANEL_ROWS = 236, 12
local pstate = { zone = nil, count = 0, more = 0 }
local cur, zoom, ox, oy = nil, 1, 0, 0
local drawn, pool, openedAt = {}, {}, -1
MP.frame = nil

function ns.MapHost() if win and win:IsShown() then return win end return _G.WorldMapFrame end

local function addArt(id, rx, ry, rw, rh, sub)
    local C = _G.C_Map
    local ok, layers = pc(C.GetMapArtLayers, id)
    local l = ok and type(layers) == "table" and layers[1]
    if not l then return end
    local ok2, files = pc(C.GetMapArtLayerTextures, id, 1)
    if not (ok2 and type(files) == "table") then return end
    for i, t in ipairs(MP.Tiles(l)) do
        if files[i] then drawn[#drawn + 1] = { file = files[i], x = rx + t.x * rw, y = ry + t.y * rh, w = t.w * rw, h = t.h * rh, u2 = t.u2, v2 = t.v2, sub = sub } end
    end
end
-- the tiles of a map: its own art, and on a continent each zone's art inside its rect (the stitched view)
function MP.Collect(id)
    drawn = {}
    local C = _G.C_Map
    if not (id and C) then return drawn end
    addArt(id, 0, 0, 1, 1, 0)
    local i = info(id)
    local ZONE = (_G.Enum and _G.Enum.UIMapType and _G.Enum.UIMapType.Zone) or 3
    if i and i.mapType == ((_G.Enum and _G.Enum.UIMapType and _G.Enum.UIMapType.Continent) or 2) then
        local ok, kids = pc(C.GetMapChildrenInfo, id, ZONE, false)
        for _, k in ipairs(ok and type(kids) == "table" and kids or {}) do
            if (k.mapType or ZONE) == ZONE then
                local ok2, x0, x1, y0, y1 = pc(C.GetMapRectOnMap, k.mapID, id)
                if ok2 and tonumber(x0) and tonumber(x1) and x1 > x0 and y1 > y0 then addArt(k.mapID, x0, y0, x1 - x0, y1 - y0, 1) end
            end
        end
    end
    return drawn
end
function MP.Drawn() return drawn end

---------------------------------------------------------------- F315 quest side panel
local function panelOn() local v = db().questPanel; return v ~= false end
local function refreshPanel()
    if not (win and panel) then return end
    local QL = ns.QuestList
    local i = info(cur)
    local zone = i and i.name
    local m = (QL and QL.MapRows and zone) and QL.MapRows(zone, PANEL_ROWS) or { rows = {}, more = 0, done = 0, total = 0 }
    pstate.zone, pstate.count, pstate.more = zone, #m.rows, m.more
    pstate.rows = m.rows
    if not panelOn() then return end
    phead:SetText(#m.rows > 0 and string.format(L["%s: %.0f/%.0f quests done"], zone, m.done, m.total) or (zone and zone ~= "" and L["No open quests here"] or ""))
    for n = 1, PANEL_ROWS do
        local r, d = prow[n], m.rows[n]
        if d then
            r.d = d
            r.icon:SetItem(d.icon, 1)
            r.name:SetText(string.format("[%s] %s", tostring(d.level or "?"), d.name))
            r.sub:SetText(d.tracked and L["Tracked"] or (d.step or ""))
            r.val:SetText(d.st == "log" and "|cffF0B938" .. L["In log"] .. "|r" or L["Open"])
            r.tip = { d.name, d.st == "log" and L["in your quest log"] or L["you can take it now"], d.step, L["Click: map pin and arrow to the giver"],
                d.st == "log" and L["Right-click: track or untrack"] or nil, d.st == "log" and L["Shift+right-click: abandon (the game asks first)"] or nil }
            r:Show()
        else r.d = nil; r:Hide() end
    end
    pfoot:SetText(m.more > 0 and string.format(L["+%.0f more in Levelling > Quests"], m.more) or "")
end
local function layoutPanel()
    if not (win and panel) then return end
    local on = panelOn()
    panel:SetShown(on)
    win:SetWidth(MP.VW + 16 + (on and PANEL_W + 4 or 0))
end
function MP.QuestPanelState()
    return { shown = panelOn(), zone = pstate.zone, count = pstate.count, more = pstate.more, rows = pstate.rows or {} }
end
function MP.TogglePanel(v)
    if v == nil then v = not panelOn() end
    db().questPanel = v and true or false
    layoutPanel(); refreshPanel()
    return panelOn()
end
local function buildPanel(f)
    local T = ns.Theme
    panel = _G.CreateFrame("Frame", nil, f)
    panel:SetSize(PANEL_W, MP.VH); panel:SetPoint("TOPLEFT", view, "TOPRIGHT", 4, 0)
    phead = T.Text(panel, "", T.C.gold); phead:SetPoint("TOPLEFT", 4, -2); phead:SetPoint("RIGHT", panel, "RIGHT", -4, 0); phead:SetWordWrap(false)
    pfoot = T.Text(panel, "", T.C.muted); pfoot:SetPoint("BOTTOMLEFT", 4, 2); pfoot:SetPoint("RIGHT", panel, "RIGHT", -4, 0); pfoot:SetWordWrap(false)
    prow = {}
    for n = 1, PANEL_ROWS do
        local r = T.Row(panel, 40)
        r:SetPoint("TOPLEFT", 0, -22 - (n - 1) * 42); r:SetPoint("RIGHT", panel, "RIGHT", 0, 0)
        r.val:SetWidth(54)
        r.name:ClearAllPoints(); r.name:SetPoint("BOTTOMLEFT", r.icon, "RIGHT", 6, 1); r.name:SetPoint("RIGHT", r.val, "LEFT", -4, 0)
        r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.icon, "RIGHT", 6, -2); r.sub:SetPoint("RIGHT", r.val, "LEFT", -4, 0)
        pcall(r.RegisterForClicks, r, "LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn) MP.PanelClick(self.d, btn) end)
        r:Hide()
        prow[n] = r
    end
end
-- one row click: left = giver pin; right = track; shift+right = abandon (both need the quest in the log; each is one click)
function MP.PanelClick(d, btn)
    if not d then return false end
    local QL = ns.QuestList
    if btn == "RightButton" then
        if d.st ~= "log" or not QL then return false end
        local shift = type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown()
        local ok = shift and QL.Abandon(d.id) or (not shift and QL.Track(d.id))
        refreshPanel()
        return ok and true or false
    end
    local pt = QL and QL.Giver(d.id)
    if pt and ns.Way and ns.Way.Set then ns.Way.Set({ pt }); return true end
    return false
end
local function layout()
    if not canvas then return end
    local cw, ch = MP.VW * zoom, MP.VH * zoom
    canvas:SetSize(cw, ch)
    canvas:ClearAllPoints(); canvas:SetPoint("TOPLEFT", view, "TOPLEFT", ox, -oy)
    for i, d in ipairs(drawn) do
        local t = pool[i]
        t:SetSize(d.w * cw, d.h * ch)
        t:ClearAllPoints(); t:SetPoint("TOPLEFT", canvas, "TOPLEFT", d.x * cw, -d.y * ch)
    end
    layoutOverlays() -- P3A.2: the undiscovered-subzone outlines follow zoom and pan with the canvas
end
-- our layers on our canvas (each draws on ns.MapHost())
function MP.Refresh()
    if not MP.IsShown() then return end
    if ns.MapLayer then pc(ns.MapLayer.Refresh) end
    if ns.Marks then pc(ns.Marks.RefreshWorld) end
    if ns.Way and ns.Way.RouteDraw then pc(ns.Way.RouteDraw) end
    if ns.Positions then pc(ns.Positions.Refresh) end -- guildmate dots (wave-6 merge fix: they drew only on Blizzard's hidden map)
    pc(MP.RefreshOverlays) -- P3A.2: undiscovered-subzone cartography (SetMap and SetZoom both refresh)
end
-- P3A.1: where is the player, as fractions of the map on screen? Direct when the game reports it; otherwise the player's own map is
-- projected onto the view through world coordinates; inside an instance on the overworld the arrow pins the instance's overworld
-- entrance (the centre of the instance's rect on its parent map) with a "You (inside <Instance>)" tooltip. The arrow never vanishes.
local function xyOn(C, m)
    if not (m and C.GetPlayerMapPosition) then return end
    local ok, p = pc(C.GetPlayerMapPosition, m, "player")
    if not (ok and type(p) == "table") then return end
    local x, y
    if p.GetXY then x, y = p:GetXY() else x, y = p.x, p.y end
    x, y = tonumber(x), tonumber(y)
    if x and y and x > 0 and y > 0 and x < 1 and y < 1 then return x, y end
end
local function project(C, fromMap, x, y, toMap)
    if fromMap == toMap then return x, y end
    if not (C.GetWorldPosFromMapPos and C.GetMapPosFromWorldPos) then return end
    local pos = _G.CreateVector2D and _G.CreateVector2D(x, y) or { x = x, y = y }
    local okw, a, b = pc(C.GetWorldPosFromMapPos, fromMap, pos)
    local w = type(a) == "table" and a or (type(b) == "table" and b or nil)
    if not w then return end
    local okm, c, d = pc(C.GetMapPosFromWorldPos, w, toMap)
    local t = type(c) == "table" and c or (type(d) == "table" and d or nil)
    if not t then return end
    local tx, ty = tonumber(t.x), tonumber(t.y)
    if tx and ty and tx >= 0 and tx <= 1 and ty >= 0 and ty <= 1 then return tx, ty end
end
local function arrowXY()
    local C = _G.C_Map
    if not (C and C.GetBestMapForUnit) then return end
    local x, y = xyOn(C, cur)
    if x then return x, y, "direct", nil end
    local okB, best = pc(C.GetBestMapForUnit, "player")
    if not (okB and best and best ~= cur and C.GetMapInfo) then return end
    local bi = info(best)
    if bi and (bi.mapType or 0) >= 4 and bi.parentMapID and bi.parentMapID > 0 and C.GetMapRectOnMap then
        local okr, x0, x1, y0, y1 = pc(C.GetMapRectOnMap, best, bi.parentMapID)
        if okr and tonumber(x0) and tonumber(x1) then
            local px, py = project(C, bi.parentMapID, (x0 + x1) / 2, (y0 + y1) / 2, cur)
            if px then return px, py, "entrance", L["You (inside %s)"]:format(bi.name or "?") end
        end
        return
    end
    local bx, by = xyOn(C, best)
    if not bx then return end
    local px, py = project(C, best, bx, by, cur)
    if px then return px, py, "projected", nil end
end
local function placeArrow()
    if not arrow then return end
    local x, y, mode, tip = arrowXY()
    if not (x and y) then arrow:Hide(); return end
    arrow._mode, arrow._tip = mode, tip
    arrow:ClearAllPoints(); arrow:SetPoint("CENTER", canvas, "TOPLEFT", x * canvas:GetWidth(), -y * canvas:GetHeight())
    local okF, f = pc(_G.GetPlayerFacing)
    if okF and tonumber(f) and arrow.SetRotation then arrow:SetRotation(f) end
    arrow:Show()
end
-- P3A.1: the locator ring pulses gold/cyan for a few seconds after the map opens or Me is clicked, then rests
local function pulseRing()
    if not ring then return end
    local t = now()
    if arrow and arrow:IsShown() and t < pulseUntil then
        local ph = (pulseUntil - t) * 1.5
        local k = 0.5 + 0.5 * math.sin(ph * 6.2831853)
        ring:SetColorTexture(1 - k, 0.82 + 0.08 * k, k, 0.45 + 0.45 * math.abs(math.sin(ph * 3.14159265)))
        ring:Show()
    else ring:Hide() end
end
function MP.ArrowInfo()
    local x, y, mode, tip = arrowXY()
    return { x = x, y = y, mode = mode, tip = tip, map = cur, shown = not not (arrow and arrow:IsShown()) }
end

---------------------------------------------------------------- P3A.2 cartography: undiscovered subzones
-- TorporSim_Data/MapOverlays.lua (tools/build-map-overlays.mjs from the installed OpenMap's Explore.lua) carries every
-- "Explore <zone>" achievement piece: the subzone's edges in zone-map fractions, Douglas-Peucker simplified. 100% of the
-- terrain stays visible everywhere; only subzones the game reports unexplored (C_MapExplorationInfo.GetExploredMapTextures
-- empty) get the cartographer styling: a crisp 1.5px dashed outline plus one of nine tints, and an "Undiscovered: <Subzone>"
-- hover label. The tint is saved (Settings > map.overlayTint); the dashes and tint follow zoom and pan with the canvas.
MP.TINTS = {
    darkened = { 0, 0, 0, 0.45 }, faded = { 0, 0, 0, 0.25 }, gray = { 0.45, 0.45, 0.45, 0.4 }, blue = { 0.15, 0.3, 0.6, 0.4 },
    gold = { 0.85, 0.65, 0.1, 0.4 }, green = { 0.15, 0.55, 0.25, 0.4 }, red = { 0.65, 0.15, 0.15, 0.4 },
    purple = { 0.45, 0.2, 0.55, 0.4 }, original = { 0, 0, 0, 0 },
}
local ovPool, ovSegs, ovState = {}, {}, { shown = 0, explored = 0 }
local DASH, GAP = 6, 4 -- canvas px: the dash pattern of the cartographer outline

local function subzoneName(p)
    if p.name and p.name ~= "" then return p.name end
    local i = info(p.area)
    return i and i.name or nil
end
local function explored(area)
    local C = _G.C_MapExplorationInfo
    if not (C and type(C.GetExploredMapTextures) == "function") then return false end
    local ok, t = pc(C.GetExploredMapTextures, cur, area)
    return ok and type(t) == "table" and #t > 0 and true or false
end
local function sdb() -- the saved cartography settings live at TorporSimDB.map, top level (tests and settings UI read it there)
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.map) ~= "table" then _G.TorporSimDB.map = {} end
    return _G.TorporSimDB.map
end
function MP.Tint()
    local v = sdb().overlayTint
    return (v and MP.TINTS[v]) and v or "darkened"
end
function MP.SetTint(name)
    if not (name and MP.TINTS[name]) then return false end
    sdb().overlayTint = name
    MP.RefreshOverlays(); layoutOverlays()
    return true
end
function MP.Canvas() return canvas end
function MP.OverlayState() return { map = cur, tint = MP.Tint(), shown = ovState.shown, explored = ovState.explored } end
local function ovFrame(i)
    local f = ovPool[i]
    if f and f:GetParent() ~= canvas then f:SetParent(canvas); f:SetFrameLevel((canvas:GetFrameLevel() or 1) + 20) end
    if f then return f end
    f = _G.CreateFrame("Frame", nil, canvas)
    f:SetFrameLevel((canvas:GetFrameLevel() or 1) + 20)
    f.t = f:CreateTexture(nil, "OVERLAY"); f.t:SetAllPoints()
    f:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if G and self.tip then pc(G.SetOwner, G, self, "ANCHOR_RIGHT"); pc(G.SetText, G, self.tip); pc(G.Show, G) end
    end)
    f:SetScript("OnLeave", function() local G = _G.GameTooltip; if G then pc(G.Hide, G) end end)
    ovPool[i] = f
    return f
end
-- the dash fragments of one logical edge at the current zoom (fractions of the zone map): a 6px dash, 4px gap, on the canvas
local function dashPieces(s)
    local cw, ch = MP.VW * zoom, MP.VH * zoom
    local dx, dy = (s.x2 - s.x1) * cw, (s.y2 - s.y1) * ch
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then return nil end
    local n = math.max(1, math.floor(len / (DASH + GAP)))
    local out = {}
    for j = 0, n - 1 do
        local t0, t1 = j / n, (j + DASH / (DASH + GAP)) / n
        out[#out + 1] = { x1 = s.x1 + (s.x2 - s.x1) * t0, y1 = s.y1 + (s.y2 - s.y1) * t0, x2 = s.x1 + (s.x2 - s.x1) * t1, y2 = s.y1 + (s.y2 - s.y1) * t1 }
    end
    return out
end
-- rebuild the draw list of the current map: one tint quad per undiscovered subzone (under its dashes), then the dash fragments
function MP.RefreshOverlays()
    ovState = { shown = 0, explored = 0 }
    ovSegs = {}
    if not (canvas and cur) then
        for i = 1, #ovPool do ovPool[i]:Hide() end
        return 0
    end
    local MO = ns.MapOverlays
    local list = (MO and MO.pieces and MO.pieces[cur]) or {}
    local tint = MP.TINTS[MP.Tint()]
    local edges, quads = {}, {}
    for _, p in ipairs(list) do
        if explored(p.area) then
            ovState.explored = ovState.explored + 1
        else
            ovState.shown = ovState.shown + 1
            local tip = L["Undiscovered: "] .. (subzoneName(p) or tostring(p.area))
            if not p.indoor then
                local x0, y0, x1, y1 = 1, 1, 0, 0
                for _, loop in ipairs(p.loops or {}) do
                    for i = 1, #loop - 1, 2 do
                        local x, y = loop[i], loop[i + 1]
                        if x and y then
                            if x < x0 then x0 = x end; if y < y0 then y0 = y end
                            if x > x1 then x1 = x end; if y > y1 then y1 = y end
                        end
                    end
                    for i = 1, #loop - 2, 2 do
                        local xa, ya, xb, yb = loop[i], loop[i + 1], loop[i + 2], loop[i + 3]
                        if xa and ya and xb and yb and (xa ~= xb or ya ~= yb) then edges[#edges + 1] = { x1 = xa, y1 = ya, x2 = xb, y2 = yb, tip = tip, area = p.area } end
                    end
                    local fx, fy, lx, ly = loop[1], loop[2], loop[#loop - 1], loop[#loop] -- close the silhouette
                    if fx and fy and lx and ly and (fx ~= lx or fy ~= ly) then edges[#edges + 1] = { x1 = lx, y1 = ly, x2 = fx, y2 = fy, tip = tip, area = p.area } end
                end
                if x1 > x0 and tint[4] > 0 then quads[#quads + 1] = { tint = true, x1 = x0, y1 = y0, x2 = x1, y2 = y1, tip = tip, area = p.area } end
            end
        end
    end
    for _, q in ipairs(quads) do ovSegs[#ovSegs + 1] = q end
    for _, e in ipairs(edges) do
        for _, d in ipairs(dashPieces(e) or {}) do d.tip, d.area = e.tip, e.area; ovSegs[#ovSegs + 1] = d end
    end
    local n = 0
    for _, s in ipairs(ovSegs) do
        n = n + 1
        local f = ovFrame(n)
        f.ov, f.ovArea, f.ovTint, f.tip, f._seg = true, s.area, s.tint or nil, s.tip, s
        if s.tint then f.t:SetColorTexture(tint[1], tint[2], tint[3], tint[4]) else f.t:SetColorTexture(0.95, 0.95, 0.92, 0.95) end
        f:Show()
    end
    for i = n + 1, #ovPool do ovPool[i]:Hide() end
    ovState.shown = n -- how many outline quads and dashes are on screen now
    layoutOverlays()
    return n
end
-- place every overlay frame on the canvas at the current zoom and pan (called by layout() and after a refresh)
layoutOverlays = function()
    if not canvas then return end
    local cw, ch = MP.VW * zoom, MP.VH * zoom
    for i, s in ipairs(ovSegs) do
        local f = ovPool[i]
        if f and f:IsShown() then
            f:ClearAllPoints()
            if s.tint then
                f:SetSize((s.x2 - s.x1) * cw, (s.y2 - s.y1) * ch)
                f:SetPoint("TOPLEFT", canvas, "TOPLEFT", s.x1 * cw, -s.y1 * ch)
            else
                local dx, dy = (s.x2 - s.x1) * cw, (s.y2 - s.y1) * ch
                f:SetSize(math.max(1, math.sqrt(dx * dx + dy * dy)), 1.5)
                f:SetPoint("CENTER", canvas, "TOPLEFT", (s.x1 + s.x2) / 2 * cw, -(s.y1 + s.y2) / 2 * ch)
                if f.t.SetRotation then f.t:SetRotation(math.atan2(dy, dx)) end
            end
        end
    end
end

function MP.SetMap(id)
    local i = info(id)
    if not (i and canvas) then return false end
    cur, zoom, ox, oy = id, 1, 0, 0
    pulseUntil = now() + 4
    MP.Collect(id)
    for n, d in ipairs(drawn) do
        local t = pool[n]
        if not t then t = canvas:CreateTexture(nil, "BACKGROUND"); pool[n] = t end
        t:SetTexture(d.file); t:SetTexCoord(0, d.u2, 0, d.v2); t:SetDrawLayer("BACKGROUND", d.sub); t:Show()
    end
    for n = #drawn + 1, #pool do pool[n]:Hide() end
    title:SetText(i.name or "")
    layout(); placeArrow(); MP.Refresh(); refreshPanel()
    return true
end
function MP.SetZoom(z, cx, cy)
    z = math.max(1, math.min(MP.ZOOM_MAX, tonumber(z) or 1))
    ox, oy = MP.ZoomAt(zoom, ox, oy, cx or MP.VW / 2, cy or MP.VH / 2, z, MP.VW, MP.VH)
    zoom = z
    layout(); placeArrow(); MP.Refresh()
end
-- P3A.3: jump the view onto a map point (ship dock-to-dock jumps): switch map, zoom in, centre it
function MP.Focus(map, fx, fy)
    map = tonumber(map)
    if map and map ~= cur and not MP.SetMap(map) then return false end
    fx = math.max(0, math.min(1, tonumber(fx) or 0.5))
    fy = math.max(0, math.min(1, tonumber(fy) or 0.5))
    zoom = math.max(zoom, 2)
    ox = MP.VW / 2 - fx * MP.VW * zoom
    oy = fy * MP.VH * zoom - MP.VH / 2
    layout(); placeArrow(); MP.Refresh()
    return true
end
function MP.State()
    local i = info(cur)
    return { map = cur, name = i and i.name, zoom = zoom, open = MP.IsShown() }
end

-- hover: the zone under the cursor and its level (F254 lines from MapLayer) -> line 1, line 2
function MP.HoverAt(fx, fy)
    local C, i = _G.C_Map, nil
    if C and C.GetMapInfoAtPosition then local ok, r = pc(C.GetMapInfoAtPosition, cur, fx, fy); if ok and type(r) == "table" then i = r end end
    i = i or info(cur)
    local name = i and i.name or ""
    local ML, l1, l2, c1 = ns.MapLayer, nil, nil, nil
    if ML and ML.ZoneLines then
        local okL, lv = pc(_G.UnitLevel, "player")
        lv = okL and (ns.Safe and ns.Safe(lv) or tonumber(lv)) or 1
        l1, l2, c1 = ML.ZoneLines(name, lv, ML.FishSkill and ML.FishSkill())
    end
    local a = name .. (l1 and ("   " .. l1) or "")
    if hover1 then
        hover1:SetText(a); hover2:SetText(l2 or "")
        if c1 then hover1:SetTextColor(c1[1], c1[2], c1[3]) else hover1:SetTextColor(1, 0.82, 0) end
    end
    return a, l2
end
function MP.ClickAt(fx, fy, button)
    if button == "RightButton" then
        local i = info(cur)
        if i and tonumber(i.parentMapID) and info(i.parentMapID) then MP.SetMap(i.parentMapID) end
        return
    end
    local C = _G.C_Map
    if not (C and C.GetMapInfoAtPosition) then return end
    local ok, i = pc(C.GetMapInfoAtPosition, cur, fx, fy)
    if ok and type(i) == "table" and i.mapID and i.mapID ~= cur then MP.SetMap(i.mapID) end
end

local function cursorIn()
    local x, y = _G.GetCursorPosition()
    local s = view:GetEffectiveScale()
    return x / s - (view:GetLeft() or 0), (view:GetTop() or 0) - y / s
end
local function build()
    local T = ns.Theme
    local f = T.Panel(_G.UIParent, T.C.bg, T.C.border)
    _G.TorporSimWorldMap = f
    f:SetSize(MP.VW + 16, MP.VH + 52); f:SetFrameStrata("HIGH"); f:SetClampedToScreen(true)
    local p = db().pos
    if type(p) == "table" and p[1] then f:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", p[1], p[2]) else f:SetPoint("CENTER", 0, 20) end
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); db().pos = { self:GetLeft(), self:GetTop() } end)
    title = T.Heading(f, ""); title:SetPoint("TOPLEFT", 12, -12)
    local x = T.Button(f, "x", 22, function() f:Hide() end); x:SetPoint("TOPRIGHT", -8, -8); x.tip = L["Close"]
    local sw = T.Button(f, L["Blizzard's map"], 104, function() MP.Switch() end); sw:SetPoint("RIGHT", x, "LEFT", -6, 0)
    sw.tip = L["Open the game's world map instead (this visit only)"]
    local town = T.Button(f, L["Town"], 56, function() if ns.MapLayer then pc(ns.MapLayer.ToggleDrawer) end end); town:SetPoint("RIGHT", sw, "LEFT", -6, 0)
    town.tip = L["TorporSim town pins: choose what shows, find the nearest mailbox, repair or flight master"]
    local me = T.Button(f, L["Me"], 40, function() pulseUntil = now() + 4; MP.SetMap(MP.PlayerMap()) end); me:SetPoint("RIGHT", town, "LEFT", -6, 0); me.tip = L["Your zone"]
    local qb = T.Button(f, L["Quests"], 60, function() MP.TogglePanel() end); qb:SetPoint("RIGHT", me, "LEFT", -6, 0)
    qb.tip = L["Quest side panel: your quest log and the quests open in this zone"]
    local up = T.Button(f, L["Up"], 40, function() MP.ClickAt(0, 0, "RightButton") end); up:SetPoint("RIGHT", qb, "LEFT", -6, 0); up.tip = L["Continent (right-click on the map)"]
    view = _G.CreateFrame("Frame", nil, f)
    view:SetSize(MP.VW, MP.VH); view:SetPoint("TOPLEFT", 8, -44)
    view:SetClipsChildren(true)
    view:EnableMouse(true); view:EnableMouseWheel(true)
    local bg = view:CreateTexture(nil, "BACKGROUND", nil, -8); bg:SetAllPoints(); bg:SetColorTexture(0.03, 0.05, 0.08, 1)
    canvas = _G.CreateFrame("Frame", nil, view)
    canvas:SetFrameLevel((view:GetFrameLevel() or 1) + 1)
    -- P3A.1: a dedicated top-level child Frame above every pin/overlay frame (the old MinimapArrow texture rendered blank)
    arrow = _G.CreateFrame("Frame", nil, canvas)
    arrow:SetSize(26, 26); arrow:SetFrameLevel((canvas:GetFrameLevel() or 1) + 95)
    local at = arrow:CreateTexture(nil, "OVERLAY"); at:SetAllPoints(); at:SetTexture(ME_ARROW)
    ring = arrow:CreateTexture(nil, "OVERLAY", nil, -1); ring:SetSize(40, 40); ring:SetPoint("CENTER")
    ring:SetColorTexture(1, 0.82, 0, 0.8); ring:Hide()
    arrow:SetScript("OnEnter", function(self)
        if self._tip and _G.GameTooltip then local t = _G.GameTooltip; t:SetOwner(self, "ANCHOR_BOTTOM"); t:SetText(self._tip); t:Show() end
    end)
    arrow:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    buildPanel(f); layoutPanel()
    local hold = _G.CreateFrame("Frame", nil, f); hold:SetFrameLevel((canvas:GetFrameLevel() or 1) + 60)
    hold:SetSize(420, 36); hold:SetPoint("TOP", view, "TOP", 0, -8)
    hover1 = hold:CreateFontString(nil, "OVERLAY", "GameFontNormal"); hover1:SetPoint("TOP", 0, 0)
    hover2 = hold:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); hover2:SetPoint("TOP", hover1, "BOTTOM", 0, -2)
    local drag, acc
    view:SetScript("OnMouseWheel", function(_, d) local cx, cy = cursorIn(); MP.SetZoom(zoom * (d > 0 and 1.25 or 0.8), cx, cy) end)
    view:SetScript("OnMouseDown", function(_, b) if b == "LeftButton" then local cx, cy = cursorIn(); drag = { cx, cy, ox, oy, moved = false } end end)
    view:SetScript("OnMouseUp", function(_, b)
        local d = drag; drag = nil
        if d and d.moved then return end
        local cx, cy = cursorIn()
        MP.ClickAt((cx - ox) / (MP.VW * zoom), (cy - oy) / (MP.VH * zoom), b)
    end)
    view:SetScript("OnUpdate", function(_, dt)
        if drag then
            local cx, cy = cursorIn()
            if math.abs(cx - drag[1]) + math.abs(cy - drag[2]) > 4 then drag.moved = true end
            if drag.moved then ox, oy = MP.Clamp(zoom, drag[3] + cx - drag[1], drag[4] + cy - drag[2], MP.VW, MP.VH); layout() end
        end
        acc = (acc or 0) + (tonumber(dt) or 0)
        if acc < 0.1 then return end -- 10 Hz, only while the map is open
        acc = 0
        placeArrow(); pulseRing()
        if view:IsMouseOver() then local cx, cy = cursorIn(); MP.HoverAt((cx - ox) / (MP.VW * zoom), (cy - oy) / (MP.VH * zoom)) else hover1:SetText(""); hover2:SetText("") end
    end)
    function f.GetCanvas() return canvas end
    function f.GetMapID() return cur end
    f.ScrollContainer = view
    f:SetScript("OnHide", function()
        if ns.MapLayer and ns.MapLayer.drawer then ns.MapLayer.drawer:Hide() end
        if not MP.swapping and ns.Swap then ns.Swap.Restore("map") end
    end)
    T.EscClose(f)
    if T.Skin then pc(T.Skin, f) end
    win, MP.frame = f, f
    layoutPanel() -- win did not exist during the buildPanel/layoutPanel call above: widen for the quest panel now
    f:Hide() -- shown by Open (a new frame starts shown)
    return f
end

function MP.PlayerMap()
    local C = _G.C_Map
    local ok, id = pc(C and C.GetBestMapForUnit, "player")
    return ok and id or cur
end
function MP.IsShown() return win ~= nil and win:IsShown() end
local function useBlizzard() return ns.Swap and ns.Swap.UseBlizzard("map") or false end
-- open ours on a map (or the player's): false while the player uses Blizzard's map
function MP.Open(id)
    if useBlizzard() or not _G.CreateFrame then return false end
    if not win then build() end
    if not win:IsShown() then openedAt = now() end
    win:Show()
    MP.SetMap(id or MP.PlayerMap())
    return true
end
function MP.Close() if win then win:Hide() end end
-- the switch button: Blizzard's map for this visit, on the map we were showing
function MP.Switch()
    local id = cur
    if ns.Swap then ns.Swap.Switch("map") end
    -- ours opened by Where / John / Me is not the swap's: close it here too, without Restore undoing the switch
    if useBlizzard() and MP.IsShown() then MP.swapping = true; MP.Close(); MP.swapping = false end
    local C = _G.C_Map
    if useBlizzard() and id and C and C.OpenWorldMap and not combat() then pc(C.OpenWorldMap, id) end
end

---------------------------------------------------------------- hooks: swap, the M key, follow Blizzard's map
local hookedToggle, hookedWM
local function hookBlizzard()
    if not hookedToggle and type(_G.ToggleWorldMap) == "function" and type(_G.hooksecurefunc) == "function" then
        hookedToggle = true
        -- M with ours already open (opened before this frame): close ours. Theirs was shown and hidden again by the swap.
        _G.hooksecurefunc("ToggleWorldMap", function() if MP.IsShown() and openedAt < now() and not useBlizzard() and not combat() then MP.Close() end end)
    end
    local WM = _G.WorldMapFrame
    if not hookedWM and type(WM) == "table" and type(WM.OnMapChanged) == "function" and type(_G.hooksecurefunc) == "function" then
        hookedWM = true
        _G.hooksecurefunc(WM, "OnMapChanged", function(self)
            if not MP.IsShown() then return end
            local ok, id = pc(self.GetMapID, self)
            if ok and id and id ~= cur then MP.SetMap(id) end
        end)
    end
end
hookBlizzard()

if ns.Swap then
    ns.Swap.Register("map", { frame = "WorldMapFrame", label = L["world map"], mode = "hide",
        tip = L["In combat the game's map opens as usual."],
        show = function(f)
            if MP.IsShown() then return end -- the M key again: the ToggleWorldMap post-hook closes ours
            local ok, id = pc(f.GetMapID, f)
            MP.Open(ok and id or nil)
        end,
        hide = function() MP.swapping = true; MP.Close(); MP.swapping = false end,
        skip = function() return combat() end }) -- Blizzard's map in combat (secure quest/waypoint code)
end

if _G.CreateFrame then
    pcall(function()
        local ev = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED" }) do pcall(ev.RegisterEvent, ev, e) end
        ev:SetScript("OnEvent", function(_, e)
            if e == "ADDON_LOADED" then hookBlizzard()
            elseif e == "ZONE_CHANGED_NEW_AREA" and MP.IsShown() then placeArrow()
            elseif e ~= "ZONE_CHANGED_NEW_AREA" and MP.IsShown() then if ns.QuestList then ns.QuestList.Stale() end; refreshPanel() end
        end)
    end)
end

---------------------------------------------------------------- John tools (F300)
local function mapByName(name)
    local W = ns.Way
    local id = W and W.MapByName and W.MapByName(name)
    if id then return id end
    local low = tostring(name):lower()
    for i = 1, 3000 do local m = info(i); if m and m.name and m.name:lower() == low and (m.mapType or 3) <= 3 then return i end end
end
local TL = ns.Tools
if TL then
    TL.Register("map.view", { kind = "read", desc = "The TorporSim world map window: open or not, the map shown and the zoom",
        returns = "{ open, map, name, zoom }", run = function() return MP.State() end })
    TL.Register("map.open", { kind = "action", desc = "Open the TorporSim world map on a zone or continent by name (empty: the player's zone)",
        args = { zone = { type = "string", max = 60 } }, returns = "{ map, name }", run = function(a)
            local id = a.zone and a.zone ~= "" and mapByName(a.zone) or nil
            if a.zone and a.zone ~= "" and not id then error("no map by that name", 0) end
            if not MP.Open(id) then error("the player uses Blizzard's world map", 0) end
            local s = MP.State()
            return { map = s.map, name = s.name }
        end })
    TL.Register("map.quests", { kind = "action", desc = "Show or hide the quest side panel of the TorporSim world map",
        args = { show = { type = "boolean" } }, returns = "{ shown }", run = function(a) return { shown = MP.TogglePanel(a.show) } end })
    TL.Register("map.switch", { kind = "action", desc = "Switch between the TorporSim world map and Blizzard's for this visit",
        run = function() MP.Switch(); return true end })
end

return MP
