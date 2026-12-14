-- TorporSim: 4.21 P3B.2 — the floating/dockable dungeon floor map window (master prompt PHASE 3B.2). The window
-- hosts the floor-map canvas plus the 10 Hz player arrow (rotated by GetPlayerFacing, gold ring when exact /
-- cyan when dead-reckoned). The geometry (Route/Branches/Pins/PartyDots) is complete and pure so the suite tests
-- it without a client; frame rendering of the pins/route/branches/party dots is NOT wired yet (review r1 nit 4),
-- so only the arrow and its ring are drawn. The frame wiring is guarded and never builds in combat
-- (Tracker.DungeonWindow opens it out of combat only).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local D = {}
ns.DungeonMapWindow = D

D.W, D.H = 420, 420
D.CONTROLS = { "map", "world", "follow", "fit", "gear", "close" }
D.DIM = 300 -- a party dot older than this dims instead of popping out (same TTL as the world positions)

local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

-- the main route: the entrance pin, then every boss in the data's order, floor by floor
function D.Route(floors)
    local out = {}
    if type(floors) ~= "table" then return out end
    local ent = floors.entrance
    if ent and ent.x and ent.y then out[#out + 1] = { floor = ent.floor or 1, x = ent.x, y = ent.y } end
    for _, p in ipairs(floors.p or {}) do
        out[#out + 1] = { boss = p[1], floor = p[2] or 1, x = p[3], y = p[4] }
    end
    return out
end

function D.Branches(floors)
    if type(floors) ~= "table" then return {} end
    return floors.branches or {}
end

-- kills: { [bossName] = true }; marks: { bis = { [bossName] = true } }
function D.Pins(floors, kills, marks)
    local out, nextSet = {}, false
    kills = kills or {}; marks = marks or {}
    local bis = marks.bis or {}
    for _, p in ipairs((type(floors) == "table" and floors.p) or {}) do
        local name = p[1]
        local state = "open"
        if kills[name] then state = "killed" elseif not nextSet then state = "next"; nextSet = true end
        local quest
        for _, q in ipairs((type(floors) == "table" and floors.quests) or {}) do
            if q.boss == name then quest = q.quest; break end
        end
        out[#out + 1] = {
            boss = name, floor = p[2] or 1, x = p[3], y = p[4], state = state,
            bis = bis[name] and true or false, quest = quest,
            rare = (type(floors) == "table" and floors.rare and floors.rare[name]) and true or false,
        }
    end
    return out
end

-- class-coloured dots for everyone on this floor from the synced positions; stale ones dim, none disappear
function D.PartyDots(ui, now)
    local P = ns.Positions
    local out = {}
    if not P or not P.pos then return out end
    for _, e in pairs(P.pos) do
        if e and e.m == ui and e.x and e.y then out[#out + 1] = { who = e.who, x = e.x, y = e.y, class = e.class, t = e.t } end
    end
    table.sort(out, function(a, b) return tostring(a.who) < tostring(b.who) end)
    for _, d in ipairs(out) do d.dim = (now or 0) - (d.t or 0) > D.DIM end
    return out
end

---------------------------------------------------------------- the window
local W
function D.Opened() return W end
function D.Close()
    if W and W.root then pcall(W.root.SetShown, W.root, false) end
    W = nil
    if ns.Positions and ns.Positions.DungeonClose then ns.Positions.DungeonClose() end
end

local function mk(parent, tag)
    local f = _G.CreateFrame and _G.CreateFrame("Frame") or nil
    if not f then return nil end
    pcall(function() f.tag = tag end)
    if parent and f.SetParent then pcall(f.SetParent, f, parent) end -- frames have no AddChild in the client or the mock; SetParent is the child's method
    return f
end

function D.Open(inst, floors)
    if inCombat() then return nil end
    D.Close()
    local P = ns.Positions
    local root = mk(_G.UIParent, "root")
    if not root then return nil end
    W = { inst = inst, floors = floors or {}, root = root, floor = 1, tabs = {}, pins = {}, controls = {} }
    for _, c in ipairs(D.CONTROLS) do W.controls[#W.controls + 1] = c end
    for _, f in ipairs(W.floors.f or {}) do W.tabs[#W.tabs + 1] = { name = f.n, u = f.u } end
    local canvas = mk(root, "canvas")
    W.canvas = canvas
    if canvas.SetSize then pcall(canvas.SetSize, canvas, D.W, D.H) end -- the arrow offsets below scale by this size
    if canvas.SetPoint then pcall(canvas.SetPoint, canvas, "CENTER", root, "CENTER") end -- an un-anchored frame renders at the origin (mk already parents it)
    if canvas.CreateTexture then pcall(function() -- a plain frame draws nothing: the floor panel needs its own art
        local bg = canvas:CreateTexture(nil, "BACKGROUND", nil, -8)
        bg:SetAllPoints()
        bg:SetColorTexture(0.03, 0.05, 0.08, 1) -- fallback until the client's dungeon tiles are known
    end) end
    W.arrow = mk(canvas, "arrow")
    if W.arrow then -- an empty frame draws nothing, in game included: the arrow needs its art (Map.lua:placeArrow uses the same tga)
        if W.arrow.SetSize then pcall(W.arrow.SetSize, W.arrow, 18, 18) end
        if W.arrow.CreateTexture then pcall(function()
            local t = W.arrow:CreateTexture(nil, "OVERLAY")
            t:SetAllPoints()
            t:SetTexture("Interface\\AddOns\\TorporSim\\Media\\map_me.tga")
            W.arrowTex = t
            local ring = W.arrow:CreateTexture(nil, "OVERLAY", nil, -1)
            ring:SetSize(40, 40); ring:SetPoint("CENTER")
            ring:SetColorTexture(1, 0.82, 0, 0.8) -- a texture with no asset draws nothing in game (Map.lua:525); Tick re-tints it per tier
            W.ringTex = ring
        end) end
    end
    W.ring = { 0, 0.9, 1 }
    pcall(root.SetShown, root, true)
    W.shown = true
    if P and P.DungeonOpen then P.DungeonOpen(inst, floors) end
    D.Redraw()
    return W
end

-- boss pins + route polylines from the current floors table (called out of combat only)
function D.Redraw()
    local w = W
    if not w then return end
    local J = ns.Journal
    local kills = {}
    local inst = J and J.Instances and J.Instances[w.inst]
    if inst and J.Killed then
        local since = J.Since and J.Since(inst, (_G.time or os.time)()) or 0
        for _, p in ipairs(w.floors.p or {}) do
            if J.Killed(inst.n, p[1], since) then kills[p[1]] = true end
        end
    end
    w.pins = D.Pins(w.floors, kills, { bis = {} })
    w.route = D.Route(w.floors)
    w.branches = D.Branches(w.floors)
end

-- 10 Hz from whoever holds the window: solver step, arrow placement, ring colour by tier
function D.Tick(t, api)
    local w = W
    if not w then return end
    local P = ns.Positions
    if not P or not P.DungeonStep then return end
    local s = P.DungeonStep(api, t)
    if not s then return end
    if s.floor ~= w.floor then
        w.floor = s.floor
        for i, tb in ipairs(w.tabs) do if tb.u == (w.floors.f and w.floors.f[s.floor] and w.floors.f[s.floor].u) then w.tab = i end end
    end
    local r, g, b
    if s.exact then r, g, b = 1, 0.82, 0 else r, g, b = 0, 0.9, 1 end -- gold exact / cyan dead-reckoned
    w.ring = { r, g, b }
    local a = w.arrow
    if a then
        pcall(function() a.ring = w.ring end)
        if w.arrowTex and w.arrowTex.SetVertexColor then pcall(w.arrowTex.SetVertexColor, w.arrowTex, r, g, b) end -- the tint lands on a texture: frames have no SetVertexColor in the client (review r2)
        if w.ringTex and w.ringTex.SetColorTexture then pcall(w.ringTex.SetColorTexture, w.ringTex, r, g, b, 0.8) end
        if a.SetPoint then pcall(a.SetPoint, a, "CENTER", w.canvas, "CENTER", ((s.x or 0) - 0.5) * D.W, (0.5 - (s.y or 0)) * D.H) end -- fractions scale by the canvas, like Map.lua:placeArrow
        if a.SetShown then pcall(a.SetShown, a, true) end
        w.arrowShown = true
    end
    w.dots = D.PartyDots(w.floors.f and w.floors.f[s.floor] and w.floors.f[s.floor].u, t)
    return s
end

return D