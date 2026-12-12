-- TorporSim: arrange mode for our own on-screen parts (F216; clean-room spec wow-forever-cleanroom/specs/naowh-unlock-mode.md).
-- One overlay moves the run tracker, flight timer, session card, John's and the guide's windows, call-outs, the farm popup and the
-- alerts (toast) stack: snap to the screen centre, other parts' edges and the grid, dock edge to edge (the follower is pushed when its
-- target grows), arrow-key nudge, undo/redo/revert, named layouts per profile. Never Blizzard's or other addons' frames, never
-- EditModeManagerFrame. Out of combat only: combat start closes the mode; a secure part's move waits for PLAYER_REGEN_ENABLED.
-- Places live in TorporSimDB.arrange[profile] = { place = { key = { p, x, y [, anchor, side, along, gap] } }, layouts = { name = place } }
-- (UIParent units: x/y = the part's grow point from the screen centre, whole pixels; an anchored part keeps x/y as its fallback spot).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local A = { hist = {}, redo = {}, pending = {}, active = false, grid = false }
ns.Arrange = A
A.UNDO_MAX, A.LAYOUTS_MAX, A.NAME_MAX, A.SNAP, A.GRID, A.DEPTH = 50, 10, 20, 6, 40, 20

-- the parts: mod = the owning module (not loaded: not listed), w/h = preview size before the frame exists, grow = the point that stays
-- put when the part changes size, def = the module's own default spot (point, UIParent point, x, y). Modules call A.Attach(key, frame).
-- Strip.lua is not here: TorporSync reads its cells at the top-left corner.
A.parts = {
    tracker = { name = "Run tracker", mod = "Tracker", w = 250, h = 120, grow = "TOP", def = { "RIGHT", "RIGHT", -80, 80 } },
    flight = { name = "Flight timer", mod = "FlightTimer", w = 240, h = 58, grow = "TOP", def = { "TOP", "TOP", 0, -120 } },
    session = { name = "Session card", mod = "Session", w = 190, h = 110, grow = "CENTER", def = { "CENTER", "CENTER", 300, 0 } },
    john = { name = "John", mod = "John", w = 420, h = 320, grow = "CENTER", def = { "CENTER", "CENTER", -260, 0 } },
    guide = { name = "Guide", mod = "Guide", w = 380, h = 340, grow = "CENTER", def = { "CENTER", "CENTER", 260, 0 } },
    calls = { name = "Call to arms", mod = "Calls", w = 480, h = 120, grow = "TOP", def = { "TOP", "TOP", 0, -60 } },
    farms = { name = "Top farms popup", mod = "Farms", w = 380, h = 160, grow = "BOTTOMRIGHT", def = { "BOTTOMRIGHT", "BOTTOMRIGHT", -60, 170 } },
    alerts = { name = "Alerts", mod = "Theme", w = 320, h = 248, grow = "TOP", def = { "TOP", "TOP", 0, -120 } },
    gcd = { name = "GCD strip", mod = "ClassHelp", w = 200, h = 42, grow = "CENTER", def = { "CENTER", "CENTER", 0, -160 } }, -- F259
    drawer = { name = "Drawer strip", mod = "ClassHelp", w = 130, h = 26, grow = "TOPRIGHT", secure = true, def = { "TOPRIGHT", "TOPRIGHT", -20, -230 } }, -- F179
    lowhp = { name = "Low Health cue", mod = "ClassHelp", w = 40, h = 40, grow = "CENTER", def = { "CENTER", "CENTER", 0, -100 } }, -- F282
}
A.ORDER = { "tracker", "flight", "session", "john", "guide", "calls", "farms", "alerts", "gcd", "drawer", "lowhp" }
for k, e in pairs(A.parts) do e.key = k end

local floor, abs = math.floor, math.abs
local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = copy(v) end
    return o
end
function A.Store()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.arrange) ~= "table" then d.arrange = {} end
    local p = type(d.profileActive) == "string" and d.profileActive or "Default" -- Profiles.lua's active profile
    local s = d.arrange[p]
    if type(s) ~= "table" then s = {}; d.arrange[p] = s end
    if type(s.place) ~= "table" then s.place = {} end
    if type(s.layouts) ~= "table" then s.layouts = {} end
    return s
end
function A.Place(key) local p = A.Store().place[key]; return type(p) == "table" and tonumber(p.x) and tonumber(p.y) and p or nil end
local function listed(key) local e = A.parts[key]; return e and (e.frame or ns[e.mod] ~= nil) end

---------------------------------------------------------------- geometry (UIParent units, origin bottom-left)
local function UIP() return _G.UIParent end
local function screen() local u = UIP(); return u:GetWidth(), u:GetHeight() end
local function frac(pt) return pt:find("LEFT") and 0 or pt:find("RIGHT") and 1 or 0.5, pt:find("TOP") and 1 or pt:find("BOTTOM") and 0 or 0.5 end
local function ratio(f) -- the frame's units -> UIParent units
    local ok, a = pcall(f.GetEffectiveScale, f)
    local b = UIP():GetEffectiveScale()
    return ok and tonumber(a) and b > 0 and a / b or 1
end
local function onePixel() -- one physical pixel in UIParent units: UIParent's height over the physical height
    local ph = _G.GetPhysicalScreenSize and select(2, _G.GetPhysicalScreenSize())
    local _, H = screen()
    return (tonumber(ph) or 0) > 0 and H / ph or 1
end
local function pixel(v) local px = onePixel(); return floor(v / px + 0.5) * px end -- whole screen pixels
-- -> l, b, w, h of the part: the frame when it exists, else its saved spot (or default) at its preview size
function A.Rect(key)
    local e = A.parts[key]
    local f = e.frame
    if f then
        local l, b, w, h = f:GetRect()
        if l then local r = ratio(f); return l * r, b * r, w * r, h * r end
    end
    local W, H = screen()
    local w, h = e.w, e.h
    if f then local r = ratio(f); w, h = (f:GetWidth() or w) * r, (f:GetHeight() or h) * r end
    local p, pt, rp, x, y = A.Place(key), nil, nil, nil, nil
    if p then pt, rp, x, y = p.p or e.grow, "CENTER", p.x, p.y else pt, rp, x, y = e.def[1], e.def[2], e.def[3], e.def[4] end
    local rx, ry = frac(rp)
    local fx, fy = frac(pt)
    return W * rx + x - w * fx, H * ry + y - h * fy, w, h
end

---------------------------------------------------------------- applying places to frames
local SIDE = { -- follower's point, target's point, offset from (along, gap)
    BOTTOM = { "TOP", "BOTTOM", function(a, g) return a, -g end }, TOP = { "BOTTOM", "TOP", function(a, g) return a, g end },
    LEFT = { "RIGHT", "LEFT", function(a, g) return -g, a end }, RIGHT = { "LEFT", "RIGHT", function(a, g) return g, a end },
}
function A.Apply(key)
    local e = A.parts[key]
    local f = e and e.frame
    if not f then return end
    if e.secure and combat() then A.pending[key] = true; return end
    local p = A.Place(key)
    pcall(function()
        f:ClearAllPoints()
        if not p then for _, pt in ipairs(e.orig or {}) do f:SetPoint(unpack(pt)) end; return end
        local r = ratio(f)
        local t = p.anchor and A.parts[p.anchor]
        local s = SIDE[p.side or ""]
        if t and t.frame and s then
            local dx, dy = s[3](tonumber(p.along) or 0, tonumber(p.gap) or 0)
            f:SetPoint(s[1], t.frame, s[2], dx / r, dy / r)
        else f:SetPoint(p.p or e.grow, UIP(), "CENTER", p.x / r, p.y / r) end
    end)
end
function A.ApplyAll() for _, k in ipairs(A.ORDER) do A.Apply(k) end; if A.Paint then A.Paint() end end

-- a module made (or re-placed) its frame: remember its own anchors (Revert/Reset go back to them), put it on our saved spot
function A.Attach(key, f)
    local e = A.parts[key]
    if not (e and f) then return end
    if e.frame ~= f then
        e.frame, e.orig = f, {}
        if f.HookScript then
            pcall(f.HookScript, f, "OnShow", function() if A.Place(key) then A.Apply(key) end end)
            -- dragged by its own handle outside arrange mode: our place follows (absolute again), so login does not jump back
            pcall(f.HookScript, f, "OnDragStop", function() if A.Place(key) and not A.active then A.Capture(key) end end)
        end
    end
    e.orig = {}
    local n = f.GetNumPoints and f:GetNumPoints() or 0
    for i = 1, n do e.orig[i] = { f:GetPoint(i) } end
    A.Apply(key)
end
-- the place from the frame's current spot (absolute)
function A.Capture(key)
    local l, b, w, h = A.Rect(key)
    A.Store().place[key] = A.Absolute(key, l, b, w, h)
end
function A.Absolute(key, l, b, w, h)
    local e = A.parts[key]
    local W, H = screen()
    local fx, fy = frac(e.grow)
    return { p = e.grow, x = pixel(l + w * fx - W / 2), y = pixel(b + h * fy - H / 2) }
end

-- dock `key` to a side of `target` (gap edge to edge, along = centre offset along the side) -> true | nil, why
function A.Anchor(key, target, side, gap, along)
    if not (A.parts[key] and A.parts[target] and SIDE[side]) then return nil, "unknown" end
    local t, depth = target, 0
    while t do
        if t == key then return nil, "cycle" end
        depth = depth + 1
        if depth > A.DEPTH then return nil, "too deep" end
        local p = A.Place(t)
        t = p and p.anchor
    end
    local l, b, w, h = A.Rect(key)
    local p = A.Place(key) or A.Absolute(key, l, b, w, h)
    p.anchor, p.side, p.gap, p.along = target, side, pixel(gap or 0), pixel(along or 0)
    A.Store().place[key] = p
    A.Apply(key)
    return true
end

---------------------------------------------------------------- snap
-- -> dx, dy, dock { target, side } | nil, guides { x =, y = }
function A.Snap(key, l, b, w, h)
    local W, H = screen()
    local xs, ys = { { v = W / 2 } }, { { v = H / 2 } }
    local rects = {}
    for _, k in ipairs(A.ORDER) do
        if k ~= key and listed(k) then
            local ol, ob, ow, oh = A.Rect(k)
            rects[k] = { ol, ob, ow, oh }
            xs[#xs + 1] = { v = ol, k = k, e = "l" }; xs[#xs + 1] = { v = ol + ow / 2, k = k }; xs[#xs + 1] = { v = ol + ow, k = k, e = "r" }
            ys[#ys + 1] = { v = ob, k = k, e = "b" }; ys[#ys + 1] = { v = ob + oh / 2, k = k }; ys[#ys + 1] = { v = ob + oh, k = k, e = "t" }
        end
    end
    if A.grid then
        for i = -floor(W / 2 / A.GRID), floor(W / 2 / A.GRID) do xs[#xs + 1] = { v = W / 2 + i * A.GRID } end
        for i = -floor(H / 2 / A.GRID), floor(H / 2 / A.GRID) do ys[#ys + 1] = { v = H / 2 + i * A.GRID } end
    end
    local function best(lines, lo, size)
        local d, hit, off
        for _, o in ipairs({ 0, size / 2, size }) do
            for _, c in ipairs(lines) do
                local dd = c.v - (lo + o)
                if abs(dd) <= A.SNAP and (not d or abs(dd) < abs(d)) then d, hit, off = dd, c, o end
            end
        end
        return d or 0, hit, off
    end
    local dx, hx, ox = best(xs, l, w)
    local dy, hy, oy = best(ys, b, h)
    l, b = l + dx, b + dy
    local dock
    if hy and hy.k then
        local r = rects[hy.k]
        local over = l < r[1] + r[3] and l + w > r[1]
        if over and oy == h and hy.e == "b" then dock = { hy.k, "BOTTOM" } elseif over and oy == 0 and hy.e == "t" then dock = { hy.k, "TOP" } end
    end
    if not dock and hx and hx.k then
        local r = rects[hx.k]
        local over = b < r[2] + r[4] and b + h > r[2]
        if over and ox == w and hx.e == "l" then dock = { hx.k, "LEFT" } elseif over and ox == 0 and hx.e == "r" then dock = { hx.k, "RIGHT" } end
    end
    return dx, dy, dock, { x = hx and hx.v, y = hy and hy.v }
end

---------------------------------------------------------------- changes, undo, redo, revert
local lastKind
local function change(kind, fn)
    if not (kind == "nudge" and lastKind == "nudge:" .. tostring(A.sel)) then
        A.hist[#A.hist + 1] = copy(A.Store().place)
        while #A.hist > A.UNDO_MAX do table.remove(A.hist, 1) end
        A.redo = {}
    end
    lastKind = kind == "nudge" and ("nudge:" .. tostring(A.sel)) or kind
    fn()
    A.ApplyAll()
end
local function swap(from, to)
    if #from == 0 then return false end
    to[#to + 1] = copy(A.Store().place)
    A.Store().place = table.remove(from)
    lastKind = nil
    A.ApplyAll()
    return true
end
function A.Undo() return swap(A.hist, A.redo) end
function A.Redo() return swap(A.redo, A.hist) end
function A.Revert() change("revert", function() A.Store().place = copy(A.entry or {}) end) end
function A.Reset(key) if A.parts[key] then change("reset", function() A.Store().place[key] = nil end); return true end end

-- the plate of `key` was dropped with its bottom-left at l, b; free = no snap (modifier held)
function A.Drop(key, l, b, free)
    local _, _, w, h = A.Rect(key)
    local W, H = screen()
    local dock
    if not free then
        local dx, dy
        dx, dy, dock = A.Snap(key, l, b, w, h)
        l, b = l + dx, b + dy
    end
    l, b = math.max(0, math.min(W - w, l)), math.max(0, math.min(H - h, b))
    change("drop", function()
        A.Store().place[key] = A.Absolute(key, l, b, w, h)
        if dock then
            local tl, tb, tw, th = A.Rect(dock[1])
            local vert = dock[2] == "TOP" or dock[2] == "BOTTOM"
            local along = vert and (l + w / 2) - (tl + tw / 2) or (b + h / 2) - (tb + th / 2)
            A.Anchor(key, dock[1], dock[2], 0, along)
        end
    end)
end

function A.Select(key) A.sel, A.note = A.parts[key] and key or nil, nil; if A.Paint then A.Paint() end end -- the help line comes back
local NUDGE = { BOTTOM = function(p, dx, dy) p.along = p.along + dx; p.gap = p.gap - dy end, TOP = function(p, dx, dy) p.along = p.along + dx; p.gap = p.gap + dy end,
    LEFT = function(p, dx, dy) p.gap = p.gap - dx; p.along = p.along + dy end, RIGHT = function(p, dx, dy) p.gap = p.gap + dx; p.along = p.along + dy end }
-- move the picked part dx, dy pixels; a run of nudges on one part is one undo step
function A.Nudge(dx, dy)
    local key = A.sel
    if not key then return false end
    change("nudge", function()
        local p = A.Place(key)
        if not p then local l, b, w, h = A.Rect(key); p = A.Absolute(key, l, b, w, h); A.Store().place[key] = p end
        local px = onePixel()
        dx, dy = dx * px, dy * px
        p.x, p.y = p.x + dx, p.y + dy
        if p.anchor and NUDGE[p.side or ""] then p.along, p.gap = tonumber(p.along) or 0, tonumber(p.gap) or 0; NUDGE[p.side](p, dx, dy) end
    end)
    return true
end

---------------------------------------------------------------- layouts
local function clean(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[%c|]", ""):match("^%s*(.-)%s*$"):sub(1, A.NAME_MAX)
    return s ~= "" and s or nil
end
function A.Layouts()
    local out = {}
    for k in pairs(A.Store().layouts) do out[#out + 1] = k end
    table.sort(out)
    return out
end
-- -> name | nil, why; replace = overwrite a layout of that name (the UI asks first)
function A.SaveLayout(name, replace)
    name = clean(name)
    if not name then return nil, "no name" end
    local L = A.Store().layouts
    if L[name] and not replace then return nil, "exists" end
    if not L[name] and #A.Layouts() >= A.LAYOUTS_MAX then return nil, A.LAYOUTS_MAX .. " layouts at most" end
    L[name] = copy(A.Store().place)
    return name
end
function A.LoadLayout(name)
    local l = A.Store().layouts[name]
    if type(l) ~= "table" then return nil, "no such layout" end
    change("layout", function() A.Store().place = copy(l) end)
    return true
end
function A.RenameLayout(old, new)
    local L = A.Store().layouts
    new = clean(new)
    if not L[old] then return nil, "no such layout" end
    if not new then return nil, "no name" end
    if L[new] then return nil, "exists" end
    L[new], L[old] = L[old], nil
    return true
end
function A.DeleteLayout(name) local L = A.Store().layouts; if not L[name] then return nil, "no such layout" end; L[name] = nil; return true end

---------------------------------------------------------------- the mode: plates, guides, grid, toolbar, keys
function A.IsActive() return A.active end
local KEYS = { LEFT = { -1, 0 }, RIGHT = { 1, 0 }, UP = { 0, 1 }, DOWN = { 0, -1 } }
local function shift() local f = _G.IsShiftKeyDown; return type(f) == "function" and f() and true or false end

local function plate(key)
    local Th, e = ns.Theme, A.parts[key]
    local p = _G.CreateFrame("Button", nil, A.overlay, "BackdropTemplate")
    p:SetFrameStrata("FULLSCREEN_DIALOG"); p:SetMovable(true); p:EnableMouse(true); p:SetClampedToScreen(true); p:RegisterForDrag("LeftButton")
    if Th then Th.Backdrop(p, { 0.25, 0.65, 1, 0.28 }, Th.C.blue) end
    p.label = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); p.label:SetPoint("CENTER"); p.label:SetText(e.name)
    p:SetScript("OnClick", function() A.Select(key) end)
    local follow -- set below: the per-frame guide update, on only while this plate is dragged
    p:SetScript("OnDragStart", function(self) A.Select(key); self.dragging = true; self:SetScript("OnUpdate", follow); self:StartMoving() end)
    p:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing(); self.dragging = false; self:SetScript("OnUpdate", nil)
        if A.guideX then A.guideX:Hide(); A.guideY:Hide() end
        A.Drop(key, self:GetLeft() or 0, self:GetBottom() or 0, shift())
    end)
    follow = function(self) -- dragging only: the amber guide lines where the drop would snap
        if not self.dragging or shift() then return end
        local l, b, w, h = self:GetLeft(), self:GetBottom(), self:GetWidth(), self:GetHeight()
        if not l then return end
        local _, _, _, g = A.Snap(key, l, b, w, h)
        if g.x then A.guideX:ClearAllPoints(); A.guideX:SetPoint("TOP", UIP(), "TOPLEFT", g.x, 0); A.guideX:SetPoint("BOTTOM", UIP(), "BOTTOMLEFT", g.x, 0); A.guideX:Show() else A.guideX:Hide() end
        if g.y then A.guideY:ClearAllPoints(); A.guideY:SetPoint("LEFT", UIP(), "BOTTOMLEFT", 0, g.y); A.guideY:SetPoint("RIGHT", UIP(), "BOTTOMRIGHT", 0, g.y); A.guideY:Show() else A.guideY:Hide() end
    end
    return p
end

local function line(parent, c, a, w)
    local t = parent:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(c[1], c[2], c[3], a)
    if w then t:SetWidth(w) end
    return t
end
local function drawGrid()
    if A.gridLines then return end
    local W, H = screen()
    A.gridLines = {}
    local function add(i, vertical)
        local strong = i == 0 and 0.45 or (i % 5 == 0 and 0.22 or 0.1)
        local t = line(A.overlay, { 1, 1, 1 }, strong)
        if vertical then t:SetWidth(1); t:SetPoint("TOP", UIP(), "TOP", i * A.GRID, 0); t:SetPoint("BOTTOM", UIP(), "BOTTOM", i * A.GRID, 0)
        else t:SetHeight(1); t:SetPoint("LEFT", UIP(), "LEFT", 0, i * A.GRID); t:SetPoint("RIGHT", UIP(), "RIGHT", 0, i * A.GRID) end
        A.gridLines[#A.gridLines + 1] = t
    end
    for i = -floor(W / 2 / A.GRID), floor(W / 2 / A.GRID) do add(i, true) end
    for i = -floor(H / 2 / A.GRID), floor(H / 2 / A.GRID) do add(i, false) end
end
function A.ToggleGrid()
    A.grid = not A.grid
    if A.overlay then
        if A.grid then drawGrid() end
        for _, t in ipairs(A.gridLines or {}) do if A.grid then t:Show() else t:Hide() end end
    end
    if A.Paint then A.Paint() end
    return A.grid
end

local function build()
    if A.overlay then return A.overlay end
    local CF, Th = _G.CreateFrame, ns.Theme
    if type(CF) ~= "function" or not Th then return nil end
    local ov = CF("Frame", nil, UIP())
    ov:SetAllPoints(UIP()); ov:SetFrameStrata("FULLSCREEN_DIALOG"); ov:Hide()
    local dim = ov:CreateTexture(nil, "BACKGROUND"); dim:SetAllPoints(); dim:SetColorTexture(0, 0, 0, 0.25)
    A.overlay, A.plates = ov, {}
    local amber = Th.C.warn
    A.guideX = line(ov, amber, 1, 1); A.guideY = line(ov, amber, 1); A.guideY:SetHeight(1); A.guideX:Hide(); A.guideY:Hide()
    -- the keyboard only out of combat (SetPropagateKeyboardInput is protected in combat); arrows, Escape and Delete are ours
    ov:SetScript("OnKeyDown", function(self, key)
        if combat() then return end
        local mine = KEYS[key] or key == "ESCAPE" or key == "DELETE"
        pcall(self.SetPropagateKeyboardInput, self, not mine)
        if KEYS[key] then local n = shift() and 10 or 1; A.Nudge(KEYS[key][1] * n, KEYS[key][2] * n)
        elseif key == "ESCAPE" then A.Exit()
        elseif key == "DELETE" and A.sel then A.Reset(A.sel) end
    end)
    -- the toolbar: a thin bar that exists only while arranging (no window)
    local bar = Th.Panel(ov, Th.C.bg, Th.C.gold)
    bar:SetFrameStrata("FULLSCREEN_DIALOG"); bar:SetFrameLevel(50); bar:SetSize(668, 62); bar:SetPoint("TOP", UIP(), "TOP", 0, -24)
    local title = Th.Heading(bar, "Arrange", 13); title:SetPoint("TOPLEFT", 10, -8)
    A.status = Th.Text(bar, "", Th.C.muted); A.status:SetPoint("LEFT", title, "RIGHT", 10, 0); A.status:SetPoint("RIGHT", -10, 0); A.status:SetWordWrap(false)
    local x = 10
    local function btn(label, w, fn, primary, tip)
        local b = Th.Button(bar, label, w, fn, primary, 22)
        b:SetPoint("BOTTOMLEFT", x, 8); x = x + w + 4; b.tip = tip
        return b
    end
    btn("Undo", 52, A.Undo); btn("Redo", 52, A.Redo)
    btn("Revert", 60, A.Revert, false, "Back to how it was when you opened arrange mode")
    A.gridBtn = btn("Grid", 52, A.ToggleGrid, false, "40 px grid; parts snap to it while it shows")
    btn("Reset part", 76, function() if A.sel then A.Reset(A.sel) end end, false, "Put the picked part back where its module puts it")
    local eb = CF("EditBox", nil, bar, "InputBoxTemplate")
    eb:SetSize(96, 20); eb:SetPoint("BOTTOMLEFT", x + 6, 9); eb:SetAutoFocus(false); eb:SetMaxLetters(A.NAME_MAX); x = x + 108
    A.nameBox = eb
    local function save()
        local n = eb:GetText()
        local ok, why = A.SaveLayout(n, A.confirm == clean(n))
        if why == "exists" then A.confirm = clean(n); A.Note("'" .. clean(n) .. "' exists: click Save again to replace it") return end
        A.confirm = nil
        A.Note(ok and ("Saved layout '" .. ok .. "'") or ("Not saved: " .. tostring(why)))
        eb:ClearFocus()
    end
    eb:SetScript("OnEnterPressed", save); eb:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
    btn("Save", 48, save, false, "Save the current spots as a named layout (10 per profile)")
    btn("Layouts", 64, function()
        local L = A.Layouts()
        if #L == 0 then return A.Note("No saved layouts yet: type a name in the box and click Save") end
        A.li = (A.li or 0) % #L + 1
        A.LoadLayout(L[A.li]); eb:SetText(L[A.li])
        A.Note(string.format("Layout '%s' (%d of %d) - Undo goes back", L[A.li], A.li, #L))
    end, false, "Load the next saved layout (undoable)")
    btn("Done", 56, A.Exit, true)
    A.bar = bar
    return ov
end
function A.Note(s) A.note = s; if A.Paint then A.Paint() end end
function A.Paint()
    if not (A.overlay and A.active) then return end
    for _, k in ipairs(A.ORDER) do
        local p = A.plates[k]
        if listed(k) then
            p = p or plate(k); A.plates[k] = p
            if not p.dragging then
                local l, b, w, h = A.Rect(k)
                p:ClearAllPoints(); p:SetPoint("BOTTOMLEFT", UIP(), "BOTTOMLEFT", l, b); p:SetSize(w, h)
            end
            local sel = A.sel == k
            pcall(p.SetBackdropBorderColor, p, sel and 1 or 0.25, sel and 0.72 or 0.65, sel and 0.22 or 1, 1)
            local q = A.Place(k)
            p.label:SetText(A.parts[k].name .. (q and q.anchor and ("\n(docked to " .. A.parts[q.anchor].name .. ")") or "")
                .. ((A.parts[k].frame and A.parts[k].frame:IsShown()) and "" or "\n(not on screen now)"))
            p:Show()
        elseif p then p:Hide() end
    end
    if A.gridBtn then A.gridBtn:SetText(A.grid and "Grid on" or "Grid") end
    if A.status then
        A.status:SetText(A.note or ((A.sel and (A.parts[A.sel].name .. ": arrows 1 px, Shift 10 px. ") or "Drag a part; click to pick it. ")
            .. "Shift-drag: no snap. Esc: done."))
    end
end

-- -> true | nil, why
function A.Enter()
    if combat() then return nil, "Not in combat" end
    if A.active then return true end
    A.active, A.entry, A.hist, A.redo, A.sel, A.note, lastKind = true, copy(A.Store().place), {}, {}, nil, nil, nil
    -- the options window steps aside and comes back on exit
    local S = ns.Settings
    A.restore = nil
    if S and S.panel and S.standalone and S.panel:IsShown() then pcall(S.panel.Hide, S.panel); A.restore = true
    elseif _G.SettingsPanel and _G.SettingsPanel.IsShown and _G.SettingsPanel:IsShown() and _G.HideUIPanel then pcall(_G.HideUIPanel, _G.SettingsPanel); A.restore = true end
    local ov = build()
    if ov then
        pcall(ov.EnableKeyboard, ov, true); pcall(ov.SetPropagateKeyboardInput, ov, true)
        ov:Show()
        for _, t in ipairs(A.gridLines or {}) do if A.grid then t:Show() else t:Hide() end end
        if A.grid then drawGrid() end
        A.Paint()
    end
    return true
end
function A.Exit()
    if not A.active then return end
    A.active = false
    if A.overlay then
        if not combat() then pcall(A.overlay.EnableKeyboard, A.overlay, false) end
        A.overlay:Hide()
    end
    if A.restore and ns.Settings and ns.Settings.Open then A.restore = nil; pcall(ns.Settings.Open) end
end
function A.Toggle() if A.active then A.Exit(); return true end; return A.Enter() end

---------------------------------------------------------------- Settings row, slash, John tools, events
function A.SettingsRows(f, y)
    local Th = ns.Theme
    local b = Th and Th.Button(f, "Arrange on-screen parts", 200, function() local ok, why = A.Enter(); if not ok then say(why) end end)
    if not b then return 0 end
    b:SetPoint("TOPLEFT", 20, y); A.settingsBtn = b
    b.tip = "Move the tracker, flight timer, John, alerts and other TorporSim parts together: snap, grid, nudge, undo and named layouts.\n/tsim arrange"
    return 30
end

-- /tsim arrange [save|load|delete <name> | layouts | reset]
function A.Command(rest)
    rest = tostring(rest or "")
    local verb, arg = rest:match("^(%a+)%s*(.-)%s*$")
    if not verb then local ok, why = A.Toggle(); if not ok then say(why) end; return end
    verb = verb:lower()
    local ok, why
    if verb == "save" then ok, why = A.SaveLayout(arg, true)
    elseif verb == "load" then ok, why = A.LoadLayout(arg)
    elseif verb == "delete" then ok, why = A.DeleteLayout(arg)
    elseif verb == "reset" then change("reset", function() A.Store().place = {} end); ok = true
    elseif verb == "layouts" then local L = A.Layouts(); return say(#L > 0 and ("layouts: " .. table.concat(L, ", ")) or "no saved layouts")
    else return say("/tsim arrange [save|load|delete <name> | layouts | reset]") end
    say(ok and "arrange: done" or ("arrange: " .. tostring(why)))
end

function A.RegisterTools()
    local TL = ns.Tools
    if not TL or A.toolsDone then return end
    A.toolsDone = true
    local R = TL.Register
    R("arrange.parts", { kind = "read", desc = "TorporSim's on-screen parts (tracker, flight timer, John, alerts...) and whether the player moved or docked them",
        returns = "{ { key, name, moved, docked } }", run = function()
            local out = {}
            for _, k in ipairs(A.ORDER) do
                if listed(k) then local p = A.Place(k); out[#out + 1] = { key = k, name = A.parts[k].name, moved = p ~= nil, docked = p and p.anchor or nil } end
            end
            return out
        end })
    R("arrange.layouts", { kind = "read", desc = "The saved on-screen layouts of this profile", returns = "{ name }", run = A.Layouts })
    R("arrange.open", { kind = "action", desc = "Open arrange mode to move TorporSim's on-screen parts", run = function() local ok, why = A.Enter(); if not ok then error(why, 0) end; return true end })
    R("arrange.close", { kind = "action", desc = "Close arrange mode (changes stay)", run = function() A.Exit(); return true end })
    R("arrange.save_layout", { kind = "action", desc = "Save the current spots as a named layout (replace = overwrite one of that name)",
        args = { name = { type = "string", req = true, max = 20 }, replace = { type = "boolean" } }, returns = "name",
        run = function(a) local ok, why = A.SaveLayout(a.name, a.replace); if not ok then error(why, 0) end; return ok end })
    R("arrange.load_layout", { kind = "action", desc = "Load a saved layout (undoable)", args = { name = { type = "string", req = true, max = 20 } },
        run = function(a) local ok, why = A.LoadLayout(a.name); if not ok then error(why, 0) end; return true end })
    R("arrange.undo", { kind = "action", desc = "Undo the last arrange change", returns = "true | false", run = function() return A.Undo() end })
    R("arrange.reset_part", { kind = "action", desc = "Put one part back where its module puts it", args = { key = { type = "enum", req = true, values = A.ORDER } },
        run = function(a) return A.Reset(a.key) or false end })
end

function A.OnEvent(e)
    if e == "PLAYER_REGEN_DISABLED" then A.restore = nil; A.Exit() -- no options window popping up mid-pull
    elseif e == "PLAYER_REGEN_ENABLED" then
        local p = A.pending
        A.pending = {}
        for k in pairs(p) do A.Apply(k) end
    elseif e == "PLAYER_LOGIN" then A.RegisterTools()
    else A.ApplyAll() end -- PLAYER_ENTERING_WORLD, DISPLAY_SIZE_CHANGED, UI_SCALE_CHANGED: re-fit
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(A.OnEvent, e) end)
        A.frame = f
    end)
end

return A
