-- Widget layer for the WoW Forever mock (wow_mock.lua): frames, regions, anchors, scale, scripts, events, timers, font metrics.
-- Used by tools/ui-harness (the headless TorporSim UI runner); any test can use it too: local W = dofile(.../wow_frames.lua).install().
-- Clean-room from the public widget API docs (warcraft.wiki.gg Widget API); wowless (MIT, github.com/wowless/wowless) was read as a
-- reference for how a headless client resolves anchors, no code taken. Methods the addon calls that the client lacks stay nil, like
-- in the game, so a wrong call fails here as it would there. Coordinates: screen units, origin bottom-left (as GetLeft/GetBottom).
local W = {}

-- Helvetica / Liberation Sans advance widths (1/1000 em) for ASCII 32..126; the game font (Friz Quadrata) is close enough for
-- layout checks. FONT_K is the calibration knob (env UIH_FONT_K) when real screenshots show the measure is off.
local AFM = { 278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556,
    556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778, 667, 778,
    722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500,
    222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584 }
W.FONT_K = tonumber(os.getenv("UIH_FONT_K")) or 1.0
W.HEAD_K = 1.18 -- Cinzel Bold (the addon's headings) runs wider than the body font

-- font objects the client defines (size in px); the addon copies and scales these
local FONTOBJ = { GameFontNormal = 12, GameFontHighlight = 12, GameFontNormalSmall = 10, GameFontHighlightSmall = 10, GameFontDisable = 12,
    GameFontNormalLarge = 16, GameFontHighlightLarge = 16, GameFontDisableSmall = 10, GameFontNormalHuge = 20, GameFontWhite = 12,
    GameFontGreen = 12, GameFontRed = 12, NumberFontNormal = 12, ChatFontNormal = 14, GameTooltipText = 12, GameTooltipHeaderText = 14,
    GameFontNormalMed3 = 14, NumberFontNormalSmall = 11, NumberFontNormalLarge = 14, NumberFont_Outline_Med = 13, GameFontNormalSmall2 = 11, GameFontHighlightMedium = 14, SystemFont_Shadow_Med1 = 12, QuestFont = 13, GameFontBlack = 12 }

-- visible text of a FontString: colour codes, textures (|T..|t, counted as a glyph-sized box) and hyperlink wrappers out
function W.StripCodes(s)
    s = tostring(s or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "\1"):gsub("|A.-|a", "\1"):gsub("||", "|")
    return s
end
-- UTF-8 code points of s (invalid bytes come back as themselves)
function W.Codepoints(s)
    local out, i = {}, 1
    while i <= #s do
        local c = s:byte(i)
        local n = c < 0x80 and 1 or c >= 0xF0 and 4 or c >= 0xE0 and 3 or c >= 0xC0 and 2 or 1
        local cp = c
        if n > 1 then
            cp = c % (2 ^ (7 - n))
            for j = 1, n - 1 do cp = cp * 64 + ((s:byte(i + j) or 128) % 64) end
        end
        out[#out + 1] = cp; i = i + n
    end
    return out
end
function W.TextWidth(s, size, head)
    local w = 0
    for _, cp in ipairs(W.Codepoints(W.StripCodes(s))) do
        if cp == 1 then w = w + 1000 -- an inline texture: about one line high and wide
        elseif cp >= 32 and cp <= 126 then w = w + AFM[cp - 31]
        elseif cp ~= 10 then w = w + 556 end
    end
    return w * (size or 12) / 1000 * W.FONT_K * (head and W.HEAD_K or 1)
end

local STRATA = { WORLD = 0, BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
local LAYER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }
W.STRATA, W.LAYER = STRATA, LAYER
local FRAC = { TOPLEFT = { 0, 1 }, TOP = { .5, 1 }, TOPRIGHT = { 1, 1 }, LEFT = { 0, .5 }, CENTER = { .5, .5 }, RIGHT = { 1, .5 },
    BOTTOMLEFT = { 0, 0 }, BOTTOM = { .5, 0 }, BOTTOMRIGHT = { 1, 0 } }

---------------------------------------------------------------- the world: every object, events, timers, errors
local S -- state of the current install
local function report(err)
    S.errors[#S.errors + 1] = tostring(err)
end
-- call a script like the client: errors go to the error handler, never up into the caller
local function safe(fn, ...)
    if type(fn) ~= "function" then return end
    -- PUC lua5.1's xpcall drops extra args (LuaJIT passes them); forward through a closure instead
    local n = select("#", ...)
    local args = { ... }
    local function run() return fn(unpack(args, 1, n)) end
    local ok, err = xpcall(run, function(e) return debug.traceback(tostring(e), 2) end)
    if not ok then local h = _G.geterrorhandler and _G.geterrorhandler(); if h then pcall(h, err) else report(err) end end
end
W.safe = safe

local Obj = {}       -- methods shared by every object (index chain: kind -> Region/Frame -> Obj)
local Region, Frame, Tex, FS = {}, {}, {}, {}
local KIND = {}      -- object type -> method table
local isA = { Frame = { Frame = true }, Button = { Button = true, Frame = true }, ItemButton = { ItemButton = true, Button = true, Frame = true }, CheckButton = { CheckButton = true, Button = true, Frame = true } }

local function newObj(kind, parent, name)
    S.seq = S.seq + 1
    local o = { _kind = kind, _parent = parent, _children = {}, _regions = {}, _points = {}, _shown = true, _scale = 1, _alpha = 1,
        _scripts = {}, _hooks = {}, _seq = S.seq, _name = name, _w = 0, _h = 0 }
    setmetatable(o, { __index = KIND[kind] or Frame })
    S.objects[#S.objects + 1] = o
    if name then _G[name] = o end
    -- where it was made: the first caller outside this file (an addon file:line), for the layout flags
    for lv = 3, 10 do
        local i = debug.getinfo(lv, "Sl")
        if not i then break end
        local src = i.short_src
        if not src:find("wow_frames", 1, true) and not src:find("wow_mock", 1, true) then
            local here = src:match("([^/]+)$") .. ":" .. i.currentline
            if not o._at then o._at = here; if not src:find("Theme.lua", 1, true) and not src:find("Panels.lua", 1, true) then break end
            else o._at = o._at .. "<" .. here; break end
        end
    end
    return o
end

---------------------------------------------------------------- Obj: names, parents, visibility, alpha, scale, anchors
function Obj:GetName() return self._name end
function Obj:GetDebugName() return self._name or (self._kind .. "#" .. self._seq) end
function Obj:GetObjectType() return self._kind end
function Obj:IsObjectType(t) return self._kind == t or (isA[self._kind] and isA[self._kind][t]) or false end
function Obj:IsForbidden() return false end
function Obj:GetParent() return self._parent end
function Obj:SetParent(p)
    if type(p) == "string" then p = _G[p] end
    local old = self._parent
    if old then for i, c in ipairs(self._region and old._regions or old._children) do if c == self then table.remove(self._region and old._regions or old._children, i); break end end end
    self._parent = p
    if p then table.insert(self._region and p._regions or p._children, self) end
    S.gen = S.gen + 1; S.dirty = true
end
function Obj:IsShown() return self._shown end
function Obj:IsVisible()
    local f = self
    while f do if not f._shown then return false end; f = f._parent end
    return true
end
local function fireShow(o, what)
    if o._region then return end
    safe(o._scripts[what], o)
    for _, h in ipairs(o._hooks[what] or {}) do safe(h, o) end
    for _, c in ipairs(o._children) do if c._shown then fireShow(c, what) end end
end
function Obj:Show()
    if self._shown then return end
    local pv = not self._parent or self._parent:IsVisible()
    self._shown = true
    if pv then fireShow(self, "OnShow") end
end
function Obj:Hide()
    if not self._shown then return end
    local was = self:IsVisible()
    self._shown = false
    if was then fireShow(self, "OnHide") end
end
function Obj:SetShown(v) if v then self:Show() else self:Hide() end end
function Obj:SetAlpha(a) self._alpha = tonumber(a) or 1 end
function Obj:GetAlpha() return self._alpha end
function Obj:GetEffectiveAlpha() local a, f = 1, self; while f do a = a * (f._alpha or 1); f = f._parent end; return a end
function Obj:SetScale(s) s = tonumber(s); if s and s > 0 then self._scale = s; S.gen = S.gen + 1; S.dirty = true end end
function Obj:GetScale() return self._scale end
function Obj:GetEffectiveScale()
    local s, f = 1, self
    while f do if not f._region then s = s * (f._scale or 1) end; f = f._parent end
    return s
end
function Obj:SetIgnoreParentAlpha() end
function Obj:SetIgnoreParentScale() end

function Obj:SetPoint(point, a, b, c, d)
    point = tostring(point):upper()
    if not FRAC[point] then error("SetPoint: invalid point " .. tostring(point), 2) end
    local rel, rp, x, y
    if a == nil and type(b) == "string" then rel, rp, x, y = nil, b, c, d
    elseif a == nil or type(a) == "number" then rel, rp, x, y = nil, point, a, b
    elseif type(b) == "number" then rel, rp, x, y = a, point, b, c
    else rel, rp, x, y = a, b or point, c, d end
    if type(rel) == "string" then rel = _G[rel] end
    if rel == self then error("SetPoint: cannot anchor to itself", 2) end
    rp = tostring(rp):upper()
    local np, put = { point, rel, rp, tonumber(x) or 0, tonumber(y) or 0 }, false
    for i, p in ipairs(self._points) do if p[1] == point then self._points[i] = np; put = true; break end end
    if not put then table.insert(self._points, np) end
    S.gen = S.gen + 1; S.dirty = true
end
function Obj:SetAllPoints(rel)
    rel = rel or self._parent
    if type(rel) == "string" then rel = _G[rel] end
    self._points = { { "TOPLEFT", rel, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0 } }
    S.gen = S.gen + 1; S.dirty = true
end
function Obj:ClearAllPoints() self._points = {}; S.gen = S.gen + 1; S.dirty = true end
function Obj:GetNumPoints() return #self._points end
function Obj:GetPoint(i)
    local p = self._points[i or 1]
    if p then return p[1], p[2], p[3], p[4], p[5] end
end
function Obj:GetPointByName(name) for _, p in ipairs(self._points) do if p[1] == name then return p[1], p[2], p[3], p[4], p[5] end end end
function Obj:SetSize(w, h) self:SetWidth(w); self:SetHeight(h or w) end
function Obj:SetWidth(w)
    w = tonumber(w) or 0
    if w ~= self._w then self._w = w; S.gen = S.gen + 1; S.dirty = true; self._sizeDirty = true end
end
function Obj:SetHeight(h)
    h = tonumber(h) or 0
    if h ~= self._h then self._h = h; S.gen = S.gen + 1; S.dirty = true; self._sizeDirty = true end
end

-- rect in screen units {l, b, w, h}, or nil while the object has no usable anchors
function W.Rect(o) return o and o.__rect and o:__rect() end
function Obj:__rect()
    local g = S.gen
    if self._rgen == g then return self._r end
    if self._resolving then return nil end -- anchor loop: the client refuses it too
    self._resolving = true
    local r = self:__resolve()
    self._resolving = nil
    self._rgen, self._r = g, r
    return r
end
function Obj:__resolve()
    if self == S.root then return { l = 0, b = 0, w = S.screenW, h = S.screenH } end
    if self._scrollOf then return W.ScrollChildRect(self) end
    local s = self:GetEffectiveScale()
    local L, R, CX, T, B, CY
    for _, p in ipairs(self._points) do
        local rel = p[2] or self._parent or S.root
        local rr = rel.__rect and rel:__rect()
        if rr then
            local fr, mine = FRAC[p[3]], FRAC[p[1]]
            local x, y = rr.l + fr[1] * rr.w + p[4] * s, rr.b + fr[2] * rr.h + p[5] * s
            -- an edge two points both set: the first point set wins (LEFT + RIGHT labels keep the LEFT point's line, as in game)
            if mine[1] == 0 then L = L or x elseif mine[1] == 1 then R = R or x else CX = CX or x end
            if mine[2] == 0 then B = B or y elseif mine[2] == 1 then T = T or y else CY = CY or y end
        end
    end
    if not (L or R or CX) or not (T or B or CY) then return nil end
    local w, h = self:__natural(s, L, R)
    local l, b
    if L and R then w = R - L; l = L elseif L then l = L elseif R then l = R - w else l = CX - w / 2 end
    if not (L and R) and self._region == "fs" and not (self._w > 0) then w = self:__natural(s) end
    if T and B then h = T - B; b = B elseif B then b = B elseif T then
        if self._region == "fs" and not (self._h > 0) then h = self:__textHeight(w / s) * s end
        b = T - h
    else
        if self._region == "fs" and not (self._h > 0) then h = self:__textHeight(w / s) * s end
        b = CY - h / 2
    end
    return { l = l, b = b, w = w, h = h }
end
-- explicit size in screen units; a FontString without a width is as wide as its text
function Obj:__natural(s, L, R)
    local w, h = self._w * s, self._h * s
    if self._region == "fs" then
        if not (self._w > 0) then w = self:__textW() * s end
        if not (self._h > 0) then h = self:__lineH() * s end
    end
    return w, h
end
local function geom(name, f) Obj[name] = function(self) local r = self:__rect(); if r then return f(r, self:GetEffectiveScale()) end end end
geom("GetLeft", function(r, s) return r.l / s end)
geom("GetRight", function(r, s) return (r.l + r.w) / s end)
geom("GetBottom", function(r, s) return r.b / s end)
geom("GetTop", function(r, s) return (r.b + r.h) / s end)
geom("GetCenter", function(r, s) return (r.l + r.w / 2) / s, (r.b + r.h / 2) / s end)
geom("GetRect", function(r, s) return r.l / s, r.b / s, r.w / s, r.h / s end)
function Obj:GetWidth() local r = self:__rect(); if r then return r.w / self:GetEffectiveScale() end; return self._region == "fs" and self:__textW() or self._w end
function Obj:GetHeight() local r = self:__rect(); if r then return r.h / self:GetEffectiveScale() end; return self._h end
function Obj:GetSize() return self:GetWidth(), self:GetHeight() end
function Obj:IsRectValid() return self:__rect() ~= nil end

---------------------------------------------------------------- regions: Texture, Line, FontString
for k, v in pairs(Obj) do Region[k] = v end
function Region:GetDrawLayer() return self._layer, self._sub or 0 end
function Region:SetDrawLayer(l, sub) self._layer = l or self._layer; self._sub = sub end
function Region:SetVertexColor(r, g, b, a) self._vc = { r or 1, g or 1, b or 1, a or 1 } end
function Region:GetVertexColor() local c = self._vc or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end
for k, v in pairs(Region) do Tex[k] = v end
function Tex:SetTexture(t) self._tex = t; self._color = nil; self._atlas = nil; return t ~= nil end
function Tex:GetTexture() return self._tex end
function Tex:GetTextureFilePath() return self._tex end
function Tex:SetColorTexture(r, g, b, a) self._color = { r or 1, g or 1, b or 1, a or 1 }; self._tex = nil end
function Tex:SetAtlas(a, useSize) self._atlas = a; self._tex = nil; if useSize then self:SetSize(16, 16) end end
function Tex:GetAtlas() return self._atlas end
function Tex:SetTexCoord(...) local n = select("#", ...); local a = { ... }; if n == 4 then self._tc = a elseif n == 8 then self._tc = { a[1], a[5], a[2], a[4] } end end
function Tex:GetTexCoord() local t = self._tc or { 0, 1, 0, 1 }; return t[1], t[3], t[1], t[4], t[2], t[3], t[2], t[4] end
function Tex:SetDesaturated(v) self._desat = v and true or false end
function Tex:IsDesaturated() return self._desat end
function Tex:SetBlendMode(m) self._blend = m end
function Tex:SetGradient() end
function Tex:SetRotation(r) self._rot = r end
function Tex:SetHorizTile() end
function Tex:SetVertTile() end
function Tex:SetSnapToPixelGrid() end
function Tex:SetTexelSnappingBias() end
function Tex:SetMask() end
function Tex:AddMaskTexture() end
local Line = {}
for k, v in pairs(Tex) do Line[k] = v end
function Line:SetStartPoint(p, rel, x, y) self._start = { p, rel, x or 0, y or 0 } end
function Line:SetEndPoint(p, rel, x, y) self._end = { p, rel, x or 0, y or 0 } end
function Line:SetThickness(t) self._thick = t end
function Line:__resolve() return nil end -- lines are drawn from their two points, never as a rect

for k, v in pairs(Region) do FS[k] = v end
local function fontSize(fo) if type(fo) == "string" then fo = _G[fo] end; return type(fo) == "table" and fo._fsize or nil, fo end
function FS:SetText(t)
    if _G.issecretvalue and _G.issecretvalue(t) then t = "<secret>" end -- the client's SetText takes a secret and draws it
    if t ~= nil and type(t) ~= "string" and type(t) ~= "number" then error("bad argument #1 to 'SetText' (string expected, got " .. type(t) .. ")", 2) end
    if not self._font then error("FontString:SetText(): Font not set", 2) end
    self._text = t ~= nil and tostring(t) or nil; S.gen = S.gen + 1; S.dirty = true
end
function FS:SetFormattedText(fmt, ...) self:SetText(string.format(fmt, ...)) end
function FS:GetText() return self._text end
function FS:SetFont(path, size, flags)
    if type(path) ~= "string" or path == "" then return false end
    self._font, self._fsize, self._flags = path, tonumber(size) or 12, flags; S.gen = S.gen + 1; S.dirty = true
    return true
end
function FS:GetFont() return self._font or "Fonts\\FRIZQT__.TTF", self._fsize or 12, self._flags or "" end
function FS:SetFontObject(fo)
    local size, obj = fontSize(fo)
    if obj and type(obj) == "table" then self._font = obj._font; self._fsize = size or 12; if obj._tc and not self._tc then self._tc = obj._tc end end
    self._fobj = obj; S.gen = S.gen + 1; S.dirty = true
end
function FS:GetFontObject() return self._fobj end
function FS:SetTextColor(r, g, b, a) self._tc = { r or 1, g or 1, b or 1, a or 1 } end
function FS:GetTextColor() local c = self._tc or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end
function FS:SetJustifyH(j) self._jh = tostring(j):upper() end
function FS:GetJustifyH() return self._jh or "CENTER" end
function FS:SetJustifyV(j) self._jv = tostring(j):upper() end
function FS:GetJustifyV() return self._jv or "MIDDLE" end
function FS:SetWordWrap(v) self._wrap = v and true or false; S.gen = S.gen + 1; S.dirty = true end
function FS:GetWordWrap() return self._wrap ~= false end
function FS:SetNonSpaceWrap(v) self._nsw = v end
function FS:SetMaxLines(n) self._maxLines = tonumber(n); S.gen = S.gen + 1; S.dirty = true end
function FS:GetMaxLines() return self._maxLines or 0 end
function FS:SetSpacing(n) self._spacing = tonumber(n) or 0; S.gen = S.gen + 1; S.dirty = true end
function FS:GetSpacing() return self._spacing or 0 end
function FS:SetShadowColor() end
function FS:SetShadowOffset() end
function FS:SetIndentedWordWrap() end
function FS:SetTextHeight(h) self._fsize = tonumber(h) or self._fsize; S.gen = S.gen + 1; S.dirty = true end
function FS:IsTruncated() return W.Truncated(self) end
function FS:__isHead() return type(self._font) == "string" and self._font:find("Cinzel") ~= nil end
function FS:__size() return self._fsize or 12 end
function FS:__lineH() return self:__size() + (self._spacing or 0) end
function FS:__textW()
    local m = 0
    for line in ((self._text or "") .. "\n"):gmatch("(.-)\n") do m = math.max(m, W.TextWidth(line, self:__size(), self:__isHead())) end
    return m
end
-- the lines the text breaks into at width w (own units); no wrap: one line per \n
function FS:__lines(w)
    local out = {}
    local size, head = self:__size(), self:__isHead()
    for para in ((self._text or "") .. "\n"):gmatch("(.-)\n") do
        if self._wrap == false or not w or w <= 0 then out[#out + 1] = para
        else
            local cur = ""
            for word in para:gmatch("%S+") do
                local try = cur == "" and word or (cur .. " " .. word)
                if cur ~= "" and W.TextWidth(try, size, head) > w + 0.5 then out[#out + 1] = cur; cur = word else cur = try end
            end
            out[#out + 1] = cur
        end
    end
    return out
end
function FS:__textHeight(w)
    if (self._text or "") == "" then return 0 end
    local n = #self:__lines(w)
    if self._maxLines and self._maxLines > 0 then n = math.min(n, self._maxLines) end
    return n * self:__lineH()
end
function FS:GetStringWidth() return self:__textW() end
function FS:GetUnboundedStringWidth() return self:__textW() end
function FS:GetStringHeight()
    local r = self:__rect()
    local w = r and r.w / self:GetEffectiveScale() or nil
    return self:__textHeight(w)
end
function FS:GetNumLines() local r = self:__rect(); return #self:__lines(r and r.w / self:GetEffectiveScale()) end
-- does the text not fit its box: too wide on a line that cannot wrap, or more lines than the height or SetMaxLines allows
function W.Truncated(fs)
    if (fs._text or "") == "" then return false end
    local r = fs:__rect()
    if not r then return false end
    local s = fs:GetEffectiveScale()
    local w, h = r.w / s, r.h / s
    local lines = fs:__lines(w)
    if fs._wrap == false then
        for _, l in ipairs(lines) do if W.TextWidth(l, fs:__size(), fs:__isHead()) > w + 1 then return true, "wide" end end
    else
        for _, l in ipairs(lines) do if not l:find(" ") and W.TextWidth(l, fs:__size(), fs:__isHead()) > w + 1 then return true, "word" end end
    end
    local fixedH = fs._h > 0 or (function() local t, b for _, p in ipairs(fs._points) do local v = FRAC[p[1]][2]; if v == 1 then t = true elseif v == 0 then b = true end end; return t and b end)()
    local cap = fs._maxLines and fs._maxLines > 0 and fs._maxLines or nil
    if fixedH then cap = math.min(cap or math.huge, math.max(1, math.floor((h + 1) / fs:__lineH()))) end
    if cap and #lines > cap then return true, "lines" end
    return false
end

---------------------------------------------------------------- frames
for k, v in pairs(Obj) do Frame[k] = v end
local function region(self, ctor, kind, name, layer, tmpl, sub)
    local r = newObj(kind, self, name)
    setmetatable(r, { __index = ctor })
    r._region = kind == "FontString" and "fs" or kind == "Line" and "line" or "tex"
    r._layer, r._sub = layer or "ARTWORK", sub
    table.insert(self._regions, r)
    if kind == "FontString" then
        if tmpl then
            if type(tmpl) == "string" and not _G[tmpl] then error("CreateFontString: unknown font object '" .. tmpl .. "' (harness: add it to FONTOBJ if the client has it)", 3) end
            r:SetFontObject(tmpl)
        end
    end
    return r
end
function Frame:CreateTexture(name, layer, tmpl, sub) return region(self, Tex, "Texture", name, layer, tmpl, sub) end
function Frame:CreateMaskTexture(name, layer) return region(self, Tex, "MaskTexture", name, layer) end
function Frame:CreateLine(name, layer, tmpl, sub) return region(self, Line, "Line", name, layer, tmpl, sub) end
function Frame:CreateFontString(name, layer, tmpl) return region(self, FS, "FontString", name, layer or "ARTWORK", tmpl) end
function Frame:GetChildren() return unpack(self._children) end
function Frame:GetNumChildren() return #self._children end
function Frame:GetRegions() return unpack(self._regions) end
function Frame:GetNumRegions() return #self._regions end
function Frame:SetScript(n, fn) if not W.SCRIPTS_OK(self, n) then error(self._kind .. " doesn't have a \"" .. tostring(n) .. "\" script", 2) end; self._scripts[n] = fn end
function Frame:GetScript(n) return self._scripts[n] end
function Frame:HasScript(n) return W.SCRIPTS_OK(self, n) end
function Frame:HookScript(n, fn)
    if not W.SCRIPTS_OK(self, n) then error(self._kind .. " doesn't have a \"" .. tostring(n) .. "\" script", 2) end
    self._hooks[n] = self._hooks[n] or {}; table.insert(self._hooks[n], fn)
end
-- run a script and its hooks like the client (errors to the handler)
function W.Run(f, n, ...)
    if f._scripts[n] then safe(f._scripts[n], f, ...) end
    for _, h in ipairs(f._hooks[n] or {}) do safe(h, f, ...) end
end
function Frame:RegisterEvent(e)
    if W.CALLBACK_ONLY[e] then -- the client: ADDON_ACTION_FORBIDDEN (Blizzard's popup), which pcall does not hide; record it
        S.forbidden[#S.forbidden + 1] = "Frame:RegisterEvent(" .. e .. ")"
        W.Fire("ADDON_ACTION_FORBIDDEN", "TorporSim", "Frame:RegisterEvent()")
        error("ADDON_ACTION_FORBIDDEN: Frame:RegisterEvent(" .. e .. ")", 2)
    end
    if type(e) ~= "string" or not W.EventKnown(e) then error("Attempt to register unknown event \"" .. tostring(e) .. "\"", 2) end
    self._events = self._events or {}
    if not self._events[e] then S.evseq = S.evseq + 1; self._events[e] = S.evseq end
end
function Frame:RegisterUnitEvent(e) return self:RegisterEvent(e) end
function Frame:UnregisterEvent(e) if self._events then self._events[e] = nil end end
function Frame:UnregisterAllEvents() self._events = nil end
function Frame:IsEventRegistered(e) return self._events and self._events[e] ~= nil or false end
function Frame:RegisterAllEvents() self._allEvents = true end
function Frame:SetFrameStrata(s) self._strata = tostring(s):upper() end
function Frame:GetFrameStrata()
    local f = self
    while f do if f._strata then return f._strata end; f = f._parent end
    return "MEDIUM"
end
function Frame:SetFixedFrameStrata() end
function Frame:SetFixedFrameLevel() end
function Frame:SetFrameLevel(l) self._level = tonumber(l) end
function Frame:GetFrameLevel() if self._level then return self._level end; return self._parent and self._parent.GetFrameLevel and (self._parent:GetFrameLevel() + 1) or 0 end
function Frame:SetToplevel(v) self._top = v end
function Frame:Raise() S.raise = S.raise + 1; self._raised = S.raise end
function Frame:Lower() end
function Frame:EnableMouse(v) self._mouse = v ~= false end
function Frame:IsMouseEnabled() return self._mouse or false end
function Frame:EnableMouseWheel(v) self._wheel = v ~= false end
function Frame:IsMouseWheelEnabled() return self._wheel or false end
function Frame:EnableKeyboard(v) self._kbd = v ~= false end
function Frame:SetPropagateKeyboardInput() end
function Frame:SetMouseClickEnabled() end
function Frame:SetMouseMotionEnabled() end
function Frame:IsMouseOver() return false end
function Frame:SetMovable(v) self._movable = v end
function Frame:IsMovable() return self._movable or false end
function Frame:SetResizable(v) self._resizable = v end
function Frame:SetResizeBounds(a, b, c, d) self._bounds = { a, b, c, d } end
function Frame:GetResizeBounds() local t = self._bounds or { 0, 0, 0, 0 }; return t[1], t[2], t[3], t[4] end
function Frame:SetClampedToScreen(v) self._clamp = v end
function Frame:SetClampRectInsets() end
function Frame:SetClipsChildren(v) self._clips = v and true or false end
function Frame:DoesClipChildren() return self._clips or false end
function Frame:SetHitRectInsets() end
function Frame:SetUserPlaced() end
function Frame:IsUserPlaced() return false end
function Frame:SetDontSavePosition() end
function Frame:StartMoving() end
function Frame:StartSizing() end
function Frame:StopMovingOrSizing() end
function Frame:RegisterForDrag() end
function Frame:SetID(i) self._id = i end
function Frame:GetID() return self._id or 0 end
function Frame:SetAttribute(k, v) self._attr = self._attr or {}; self._attr[k] = v end
function Frame:GetAttribute(k) return self._attr and self._attr[k] end
function Frame:CreateAnimationGroup(name)
    local g = { _anims = {}, _parentFrame = self, _scripts = {}, _hooks = {} }
    local A = {}
    function A.CreateAnimation(gg, kind)
        local a = { _kind = kind }
        local am = {}
        for _, m in ipairs({ "SetDuration", "SetFromAlpha", "SetToAlpha", "SetStartDelay", "SetOrder", "SetScaleFrom", "SetScaleTo", "SetOffset",
            "SetSmoothing", "SetChange", "SetTarget", "SetChildKey", "SetEndDelay", "SetDegrees", "SetOrigin", "SetFromScale", "SetToScale", "SetTargetKey" }) do
            am[m] = function(s, v) s["_" .. m] = v end
        end
        function am.SetScript() end
        function am.GetDuration(s) return s._SetDuration or 0 end
        setmetatable(a, { __index = am })
        table.insert(gg._anims, a)
        return a
    end
    function A.Play(gg) gg._playing = true end
    function A.Stop(gg) gg._playing = false end
    function A.Finish(gg) gg._playing = false; W.Run(gg, "OnFinished") end
    function A.Pause(gg) gg._playing = false end
    function A.Restart(gg) gg._playing = true end
    function A.IsPlaying(gg) return gg._playing or false end
    function A.SetLooping(gg, v) gg._loop = v end
    function A.SetToFinalAlpha() end
    function A.SetScript(gg, n, fn) gg._scripts[n] = fn end
    function A.HookScript(gg, n, fn) gg._hooks[n] = gg._hooks[n] or {}; table.insert(gg._hooks[n], fn) end
    function A.GetParent(gg) return gg._parentFrame end
    function A.GetAnimations(gg) return unpack(gg._anims) end
    return setmetatable(g, { __index = A })
end
-- BackdropTemplate
local Backdrop = {}
function Backdrop:SetBackdrop(b) self._backdrop = b end
function Backdrop:GetBackdrop() return self._backdrop end
function Backdrop:SetBackdropColor(r, g, b, a) self._bdc = { r or 1, g or 1, b or 1, a or 1 } end
function Backdrop:GetBackdropColor() local c = self._bdc or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end
function Backdrop:SetBackdropBorderColor(r, g, b, a) self._bdb = { r or 1, g or 1, b or 1, a or 1 } end
function Backdrop:GetBackdropBorderColor() local c = self._bdb or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end
function Backdrop:ApplyBackdrop() end
function Backdrop:OnBackdropSizeChanged() end

-- Button
local Button = {}
for k, v in pairs(Frame) do Button[k] = v end
function Button:SetText(t)
    if not self._fs then self._fs = self:CreateFontString(nil, "ARTWORK", self._fontObj or "GameFontNormal"); self._fs:SetPoint("CENTER") end
    self._fs:SetText(t)
end
function Button:GetText() return self._fs and self._fs:GetText() end
function Button:SetFormattedText(fmt, ...) self:SetText(string.format(fmt, ...)) end
function Button:SetFontString(fs) self._fs = fs end
function Button:GetFontString() return self._fs end
function Button:GetTextWidth() return self._fs and self._fs:GetStringWidth() or 0 end
function Button:SetNormalFontObject(o) self._fontObj = o; if self._fs then self._fs:SetFontObject(o) end end
function Button:SetHighlightFontObject() end
function Button:SetDisabledFontObject() end
local function btnTex(slot, layer)
    return function(self, t)
        if type(t) == "table" then self[slot] = t; return end
        if not self[slot] then self[slot] = self:CreateTexture(nil, layer); self[slot]:SetAllPoints() end
        if t then self[slot]:SetTexture(t) end
    end
end
Button.SetNormalTexture = btnTex("_normal", "ARTWORK")
Button.SetPushedTexture = btnTex("_pushed", "ARTWORK")
Button.SetDisabledTexture = btnTex("_disabledTex", "ARTWORK")
Button.SetHighlightTexture = btnTex("_highlight", "HIGHLIGHT")
function Button:SetNormalAtlas(a) Button.SetNormalTexture(self); self._normal:SetAtlas(a) end
function Button:SetHighlightAtlas(a) Button.SetHighlightTexture(self); self._highlight:SetAtlas(a) end
function Button:SetPushedAtlas() end
function Button:GetNormalTexture() return self._normal end
function Button:GetHighlightTexture() return self._highlight end
function Button:GetPushedTexture() return self._pushed end
function Button:GetDisabledTexture() return self._disabledTex end
function Button:SetPushedTextOffset() end
function Button:RegisterForClicks() end
function Button:SetButtonState() end
function Button:LockHighlight() self._lockHl = true end
function Button:UnlockHighlight() self._lockHl = false end
function Button:IsEnabled() return not self._disabled end
function Button:Enable() if self._disabled then self._disabled = false; W.Run(self, "OnEnable") end end
function Button:Disable() if not self._disabled then self._disabled = true; W.Run(self, "OnDisable") end end
function Button:SetEnabled(v) if v then self:Enable() else self:Disable() end end
-- a click as the client delivers it: PreClick, OnClick (checkbuttons toggle first), PostClick; nothing while disabled
function Button:Click(btn)
    if self._disabled then return end
    if self._kind == "CheckButton" then self._checked = not self._checked end
    W.Run(self, "PreClick", btn or "LeftButton", false)
    W.Run(self, "OnClick", btn or "LeftButton", false)
    W.Run(self, "PostClick", btn or "LeftButton", false)
end
local Check = {}
for k, v in pairs(Button) do Check[k] = v end
function Check:SetChecked(v) self._checked = v and true or false end
function Check:GetChecked() return self._checked or false end
function Check:SetCheckedTexture() end
function Check:SetDisabledCheckedTexture() end
function Check:GetCheckedTexture() return nil end

-- EditBox
local Edit = {}
for k, v in pairs(Frame) do Edit[k] = v end
function Edit:SetText(t)
    t = t ~= nil and tostring(t) or ""
    if self._maxLetters and self._maxLetters > 0 then t = t:sub(1, self._maxLetters) end
    if self._numeric then t = t:gsub("%D", "") end
    self._text = t; self._fs:SetText(t)
    W.Run(self, "OnTextChanged", false)
end
function Edit:GetText() return self._text or "" end
function Edit:GetNumber() return tonumber(self._text) or 0 end
function Edit:SetNumber(n) self:SetText(tostring(n)) end
function Edit:Insert(t) self:SetText((self._text or "") .. tostring(t)) end
function Edit:SetFocus() if S.focus and S.focus ~= self then S.focus:ClearFocus() end; S.focus = self; W.Run(self, "OnEditFocusGained") end
function Edit:ClearFocus() if S.focus == self then S.focus = nil; W.Run(self, "OnEditFocusLost") end end
function Edit:HasFocus() return S.focus == self end
function Edit:SetAutoFocus(v) self._auto = v end
function Edit:SetNumeric(v) self._numeric = v end
function Edit:IsNumeric() return self._numeric or false end
function Edit:SetMaxLetters(n) self._maxLetters = tonumber(n) end
function Edit:GetMaxLetters() return self._maxLetters or 0 end
function Edit:SetMultiLine(v) self._multi = v end
function Edit:IsMultiLine() return self._multi or false end
function Edit:HighlightText() end
function Edit:SetCursorPosition(p) self._cursor = p end
function Edit:GetCursorPosition() return self._cursor or #(self._text or "") end
function Edit:SetTextInsets() end
function Edit:SetFontObject(o) self._fs:SetFontObject(o) end
function Edit:SetFont(...) return self._fs:SetFont(...) end
function Edit:GetFont() return self._fs:GetFont() end
function Edit:SetTextColor(...) self._fs:SetTextColor(...) end
function Edit:SetJustifyH(j) self._fs:SetJustifyH(j) end
function Edit:SetJustifyV(j) self._fs:SetJustifyV(j) end
function Edit:SetSpacing(n) self._fs:SetSpacing(n) end
function Edit:SetHistoryLines() end
function Edit:AddHistoryLine() end
function Edit:SetBlinkSpeed() end
function Edit:SetCountInvisibleLetters() end
function Edit:SetHyperlinksEnabled() end
function Edit:SetEnabled(v) self._disabled = not v end
function Edit:Enable() self._disabled = false end
function Edit:Disable() self._disabled = true end
function Edit:IsEnabled() return not self._disabled end
function Edit:IsInIMECompositionMode() return false end

-- ScrollFrame
local Scroll = {}
for k, v in pairs(Frame) do Scroll[k] = v end
function Scroll:SetScrollChild(c) self._child = c; if c and c._parent ~= self then c:SetParent(self) end; c._scrollOf = self; S.gen = S.gen + 1; S.dirty = true end
function Scroll:GetScrollChild() return self._child end
function Scroll:SetVerticalScroll(v) self._vs = math.max(0, tonumber(v) or 0); S.gen = S.gen + 1; S.dirty = true; W.Run(self, "OnVerticalScroll", self._vs) end
function Scroll:GetVerticalScroll() return self._vs or 0 end
function Scroll:SetHorizontalScroll(v) self._hs = tonumber(v) or 0; S.gen = S.gen + 1; S.dirty = true end
function Scroll:GetHorizontalScroll() return self._hs or 0 end
function Scroll:GetVerticalScrollRange() local c = self._child; if not c then return 0 end; return math.max(0, c:GetHeight() - self:GetHeight()) end
function Scroll:GetHorizontalScrollRange() return 0 end
function Scroll:UpdateScrollChildRect() end
-- a scroll child sits at the scroll frame's top-left, moved up by the scroll offset (its own anchors are ignored, as in the client)
function W.ScrollChildRect(self)
    local sf = self._scrollOf
    local rr = sf:__rect()
    if not rr then return nil end
    local s = self:GetEffectiveScale()
    local w, h = self._w * s, self._h * s
    if #self._points > 0 then local r = Obj.__resolve(self); if r then w = (self._w > 0) and w or r.w; h = (self._h > 0) and h or r.h end end
    return { l = rr.l - (sf._hs or 0) * s, b = rr.b + rr.h - h + (sf._vs or 0) * s, w = w, h = h }
end

-- Slider, StatusBar
local Slider = {}
for k, v in pairs(Frame) do Slider[k] = v end
function Slider:SetMinMaxValues(a, b) self._min, self._max = tonumber(a) or 0, tonumber(b) or 0 end
function Slider:GetMinMaxValues() return self._min or 0, self._max or 0 end
function Slider:SetValue(v)
    v = tonumber(v) or 0
    v = math.max(self._min or v, math.min(self._max or v, v))
    if v ~= self._value then self._value = v; W.Run(self, "OnValueChanged", v, false) end
end
function Slider:GetValue() return self._value or 0 end
function Slider:SetValueStep(s) self._step = s end
function Slider:GetValueStep() return self._step or 0 end
function Slider:SetObeyStepOnDrag() end
function Slider:SetOrientation(o) self._orient = o end
function Slider:SetThumbTexture(t) self._thumb = t end
function Slider:GetThumbTexture() return nil end
function Slider:SetStepsPerPage() end
function Slider:Enable() self._disabled = false end
function Slider:Disable() self._disabled = true end
function Slider:SetEnabled(v) self._disabled = not v end
function Slider:IsEnabled() return not self._disabled end
local Status = {}
for k, v in pairs(Slider) do Status[k] = v end
-- the fill is a texture region like the client's (GetStatusBarTexture returns it), sized from value/min/max so shots show the bar
local function sbFill(self)
    if not self._fill then
        self._fill = self:CreateTexture(nil, "ARTWORK")
        self._fill:SetPoint("TOPLEFT"); self._fill:SetPoint("BOTTOMLEFT")
    end
    return self._fill
end
local function sbSize(self)
    if not self._fill then return end
    local lo, hi, v = self._min or 0, self._max or 0, self._value or 0
    local frac = hi > lo and math.max(0, math.min(1, (v - lo) / (hi - lo))) or 0
    local w = self._w and self._w > 0 and self._w or (self:GetWidth() or 0)
    self._fill:SetWidth(math.max(0.01, w * frac))
    self._fill:SetShown(frac > 0)
end
function Status:SetStatusBarTexture(t) self._sbt = t; sbFill(self):SetTexture(t); sbSize(self) end
function Status:SetStatusBarColor(r, g, b, a) self._sbc = { r, g, b, a }; sbFill(self):SetVertexColor(r, g, b, a) end
function Status:GetStatusBarTexture() return self._fill end
function Status:SetMinMaxValues(a, b) self._min, self._max = tonumber(a) or 0, tonumber(b) or 0; sbSize(self) end
function Status:SetValue(v) self._value = tonumber(v) or 0; sbSize(self) end

-- GameTooltip: lines kept for tests (H.tooltip())
local Tip = {}
for k, v in pairs(Frame) do Tip[k] = v end
function Tip:SetOwner(o, anchor) self._owner = o; self._anchor = anchor; self._lines = {} end
-- Show lays the lines out as FontStrings (first line larger), so screenshots and layout checks see the tooltip
function Tip:Show()
    self._fsl = self._fsl or {}
    local w, y = 0, -8
    for i, l in ipairs(self._lines or {}) do
        local fs = self._fsl[i]
        if not fs then fs = self:CreateFontString(nil, "ARTWORK", i == 1 and "GameTooltipHeaderText" or "GameTooltipText"); self._fsl[i] = fs end
        fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 10, y); fs:SetWidth(0); fs:SetText(l); fs:Show()
        w = math.max(w, math.min(260, fs:GetStringWidth()))
        if fs:GetStringWidth() > 260 then fs:SetWidth(260) end
        y = y - fs:GetStringHeight() - 2
    end
    for i = #(self._lines or {}) + 1, #self._fsl do self._fsl[i]:Hide() end
    self:SetSize(w + 20, -y + 6)
    if not self._bdset and self.SetBackdrop then
        self._bdset = true
        self:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        self:SetBackdropColor(0.03, 0.03, 0.08, 0.92); self:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    end
    local o, a = self._owner, self._anchor or "ANCHOR_RIGHT"
    if o and o ~= W.S.ui and a ~= "ANCHOR_NONE" and a ~= "ANCHOR_CURSOR" then
        self:ClearAllPoints()
        if a == "ANCHOR_BOTTOM" then self:SetPoint("TOP", o, "BOTTOM", 0, -2)
        elseif a == "ANCHOR_TOP" then self:SetPoint("BOTTOM", o, "TOP", 0, 2)
        elseif a == "ANCHOR_LEFT" then self:SetPoint("BOTTOMRIGHT", o, "TOPLEFT", 0, 0)
        else self:SetPoint("BOTTOMLEFT", o, "TOPRIGHT", 0, 0) end
    end
    self:SetFrameStrata("TOOLTIP")
    Frame.Show(self)
end
function Tip:GetOwner() return self._owner end
function Tip:ClearLines() self._lines = {} end
function Tip:AddLine(t) self._lines = self._lines or {}; self._lines[#self._lines + 1] = tostring(t or "") end
function Tip:AddDoubleLine(a, b) self:AddLine(tostring(a or "") .. "  " .. tostring(b or "")) end
function Tip:SetText(t) self._lines = { tostring(t or "") } end
function Tip:NumLines() return #(self._lines or {}) end
function Tip:SetHyperlink(l) self:AddLine(l) end
function Tip:SetItemByID(id) self:AddLine("item:" .. tostring(id)) end
function Tip:SetUnit() end
function Tip:GetUnit() return nil end
function Tip:GetItem() return nil end
function Tip:GetSpell() return nil end
function Tip:SetSpellByID() end
function Tip:SetBagItem() end
function Tip:SetInventoryItem() end
function Tip:SetMerchantItem() end
function Tip:SetLootItem() end
function Tip:SetLootRollItem() end
function Tip:SetAuctionItem() end
function Tip:SetMinimumWidth() end
function Tip:SetPadding() end
function Tip:FadeOut() self:Hide() end
function Tip:IsOwned(o) return self._owner == o end
function Tip:AppendText(t) local l = self._lines or {}; l[#l] = (l[#l] or "") .. tostring(t) end

-- PlayerModel, ScrollingMessageFrame
local Model = {}
for k, v in pairs(Frame) do Model[k] = v end
for _, m in ipairs({ "SetUnit", "ClearModel", "SetDisplayInfo", "TryOn", "Undress", "SetPosition", "SetFacing", "SetCamDistanceScale",
    "SetModelScale", "SetPortraitZoom", "SetRotation", "SetSheathed", "RefreshUnit", "SetLight", "SetAnimation", "SetKeepModelOnHide",
    "SetCreature", "SetItem", "SetModel", "FreezeAnimation", "SetDoBlend", "SetAutoDress" }) do Model[m] = function(self, v) self["_" .. m] = v end end
function Model:GetFacing() return 0 end
local SMF = {}
for k, v in pairs(Frame) do SMF[k] = v end
function SMF:AddMessage(t, r, g, b)
    self._msgs = self._msgs or {}; self._msgs[#self._msgs + 1] = tostring(t or "")
    self._rgb = self._rgb or {}; self._rgb[#self._msgs] = r and { r, g or 1, b or 1 } or false
end
function SMF:Clear() self._msgs, self._rgb = {}, {} end
function SMF:SetFontObject(f) self._fontObj = f end
function SMF:GetNumMessages() return #(self._msgs or {}) end
for _, m in ipairs({ "SetFading", "SetMaxLines", "ScrollUp", "ScrollDown", "ScrollToBottom", "ScrollToTop", "SetJustifyH",
    "SetHyperlinksEnabled", "SetInsertMode", "SetTimeVisible", "SetFont", "SetIndentedWordWrap", "SetSpacing", "SetTextColor", "SetFadeDuration" }) do
    SMF[m] = function() end
end
function SMF:AtTop() return true end
function SMF:AtBottom() return true end

KIND.Frame, KIND.Button, KIND.CheckButton, KIND.EditBox, KIND.ScrollFrame = Frame, Button, Check, Edit, Scroll
KIND.Slider, KIND.StatusBar, KIND.GameTooltip, KIND.PlayerModel, KIND.DressUpModel = Slider, Status, Tip, Model, Model
KIND.ScrollingMessageFrame, KIND.Cooldown, KIND.Model = SMF, Frame, Model
KIND.ItemButton = Button -- the bag slot button type (ContainerFrameItemButtonTemplate)
for _, t in pairs({ Button, Check, Edit, Scroll, Slider, Status, Tip, Model, SMF }) do setmetatable(t, nil) end

-- scripts each type has (SetScript of another name errors in the client)
local COMMON = { OnShow = 1, OnHide = 1, OnEvent = 1, OnUpdate = 1, OnEnter = 1, OnLeave = 1, OnMouseDown = 1, OnMouseUp = 1,
    OnMouseWheel = 1, OnDragStart = 1, OnDragStop = 1, OnSizeChanged = 1, OnLoad = 1, OnKeyDown = 1, OnKeyUp = 1, OnReceiveDrag = 1,
    OnAttributeChanged = 1, OnTooltipSetItem = 1, OnTooltipCleared = 1, OnTooltipSetUnit = 1, OnTooltipSetSpell = 1, OnHyperlinkClick = 1,
    OnHyperlinkEnter = 1, OnHyperlinkLeave = 1, OnChar = 1 }
local EXTRA = { Button = { OnClick = 1, PreClick = 1, PostClick = 1, OnDoubleClick = 1, OnEnable = 1, OnDisable = 1 },
    EditBox = { OnTextChanged = 1, OnEnterPressed = 1, OnEscapePressed = 1, OnEditFocusGained = 1, OnEditFocusLost = 1, OnTabPressed = 1,
        OnSpacePressed = 1, OnTextSet = 1, OnCursorChanged = 1, OnInputLanguageChanged = 1, OnArrowPressed = 1 },
    ScrollFrame = { OnVerticalScroll = 1, OnHorizontalScroll = 1, OnScrollRangeChanged = 1 }, Slider = { OnValueChanged = 1, OnMinMaxChanged = 1 },
    StatusBar = { OnValueChanged = 1, OnMinMaxChanged = 1 }, ScrollingMessageFrame = { OnMessageScrollChanged = 1 }, PlayerModel = { OnModelLoaded = 1, OnAnimFinished = 1 } }
EXTRA.CheckButton, EXTRA.ItemButton, EXTRA.DressUpModel = EXTRA.Button, EXTRA.Button, EXTRA.PlayerModel
function W.SCRIPTS_OK(f, n) return COMMON[n] ~= nil or (EXTRA[f._kind] and EXTRA[f._kind][n] ~= nil) or false end

-- events the client knows (RegisterEvent of another name errors). Forever (Midnight engine): the combat log events are callback-only
-- (CallbackEvent in the API docs); Frame:RegisterEvent of one from addon code is ADDON_ACTION_FORBIDDEN, the login popup of 4.20.0.
W.NO_EVENT = {}
W.CALLBACK_ONLY = { COMBAT_LOG_EVENT_UNFILTERED = true, COMBAT_LOG_EVENT = true, COMBAT_LOG_EVENT_INTERNAL_UNFILTERED = true,
    COMBAT_LOG_APPLY_FILTER_SETTINGS = true, COMBAT_LOG_REFILTER_ENTRIES = true }
function W.EventKnown(e) return not W.NO_EVENT[e] and e:match("^[A-Z][A-Z0-9_]+$") ~= nil end

---------------------------------------------------------------- templates the addon inherits
local TEMPLATE = {}
TEMPLATE.BackdropTemplate = function(f) for k, v in pairs(Backdrop) do f[k] = v end end
TEMPLATE.TooltipBackdropTemplate = TEMPLATE.BackdropTemplate
TEMPLATE.UIPanelButtonTemplate = function(f) f:SetText(""); f:SetNormalTexture("Interface\\Buttons\\UI-Panel-Button-Up") end
TEMPLATE.UIPanelCloseButton = function(f) f:SetSize(32, 32); f:SetScript("OnClick", function(self) local p = self:GetParent(); if p then p:Hide() end end) end
TEMPLATE.UIPanelCloseButtonNoScripts = function(f) f:SetSize(32, 32) end
local function checkTpl(f)
    f:SetSize(26, 26)
    local t = f:CreateFontString(f._name and (f._name .. "Text") or nil, "ARTWORK", "GameFontNormalSmall")
    t:SetPoint("LEFT", f, "RIGHT", 2, 0)
    f.Text, f.text = t, t
end
TEMPLATE.UICheckButtonTemplate, TEMPLATE.InterfaceOptionsCheckButtonTemplate = checkTpl, checkTpl
TEMPLATE.InputBoxTemplate = function(f) f.Left = f:CreateTexture(nil, "BACKGROUND"); f.Left:SetTexture("Interface\\Common\\Common-Input-Border") end
TEMPLATE.SearchBoxTemplate = TEMPLATE.InputBoxTemplate
TEMPLATE.UIPanelScrollFrameTemplate = function(f)
    local bar = W.CreateFrame("Slider", f._name and (f._name .. "ScrollBar") or nil, f)
    bar:SetPoint("TOPLEFT", f, "TOPRIGHT", 6, -16); bar:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 16); bar:SetWidth(16)
    bar:SetScript("OnValueChanged", function(_, v) f:SetVerticalScroll(v) end)
    f.ScrollBar = bar
    f:SetScript("OnMouseWheel", function(self, d) self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - d * 20))) end)
end
TEMPLATE.FauxScrollFrameTemplate = function(f)
    TEMPLATE.UIPanelScrollFrameTemplate(f)
    local c = W.CreateFrame("Frame", nil, f); c:SetSize(1, 1); f:SetScrollChild(c)
    f.offset = 0
end
TEMPLATE.BasicFrameTemplateWithInset = function(f)
    for k, v in pairs(Backdrop) do f[k] = v end
    f.TitleText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); f.TitleText:SetPoint("TOP", 0, -5)
    f.CloseButton = W.CreateFrame("Button", nil, f, "UIPanelCloseButton"); f.CloseButton:SetPoint("TOPRIGHT", 2, 1)
    f.Inset = W.CreateFrame("Frame", nil, f); f.Inset:SetPoint("TOPLEFT", 4, -24); f.Inset:SetPoint("BOTTOMRIGHT", -4, 4)
    f.Bg = f:CreateTexture(nil, "BACKGROUND"); f.Bg:SetAllPoints(); f.Bg:SetColorTexture(0.05, 0.05, 0.05, 0.9)
end
TEMPLATE.ButtonFrameTemplate = TEMPLATE.BasicFrameTemplateWithInset
TEMPLATE.BasicFrameTemplate = TEMPLATE.BasicFrameTemplateWithInset
TEMPLATE.GameTooltipTemplate = function(f) for k, v in pairs(Backdrop) do f[k] = v end; f:Hide() end
-- OptionsSliderTemplate: a horizontal slider with $parentLow/High/Text labels (and .Low/.High/.Text)
TEMPLATE.OptionsSliderTemplate = function(f)
    f:SetSize(144, 17); if f.SetOrientation then f:SetOrientation("HORIZONTAL") end
    local n = f:GetName()
    local function fs(key, point, rel, x, y)
        local t = f:CreateFontString(n and (n .. key) or nil, "ARTWORK", key == "Text" and "GameFontNormalSmall" or "GameFontHighlightSmall")
        t:SetPoint(point, f, rel, x, y); f[key] = t
    end
    fs("Text", "BOTTOM", "TOP", 0, 0); fs("Low", "TOPLEFT", "BOTTOMLEFT", -4, 3); fs("High", "TOPRIGHT", "BOTTOMRIGHT", 4, 3)
end
TEMPLATE.SecureActionButtonTemplate = function() end
-- the game's bag slot button: its click handler reads the bag from the parent's id and the slot from its own id
TEMPLATE.ContainerFrameItemButtonTemplate = function(f)
    f._containerItem = true; f:SetSize(37, 37)
    f.icon = f:CreateTexture(f._name and (f._name .. "IconTexture") or nil, "BORDER"); f.icon:SetAllPoints(f)
    f.Count = f:CreateFontString(f._name and (f._name .. "Count") or nil, "ARTWORK", "NumberFontNormal"); f.Count:SetPoint("BOTTOMRIGHT", -2, 2)
end
TEMPLATE.SecureUnitButtonTemplate = function() end
TEMPLATE.SecureHandlerStateTemplate = function() end -- F318 action bars: the bar frame the state driver pages
TEMPLATE.SecureHandlerBaseTemplate = function() end
-- SecureGroupHeaderTemplate (FrameXML SecureGroupHeaders), the part our frames lean on: while shown, one child per unit from
-- "template" (attribute "childN"): raid1..N when IsInRaid and showRaid, else player (+ party) with showSolo/showParty;
-- startingIndex <= 0 adds 1 - startingIndex spare children (the pre-create trick), capped at maxColumns * unitsPerColumn.
-- A child's "unit" change fires its OnAttributeChanged (hooks too); re-run on every SetAttribute, Show and GROUP_ROSTER_UPDATE.
TEMPLATE.SecureGroupHeaderTemplate = function(f)
    local sa, sh = f.SetAttribute, f.Show
    local function units(self)
        local function a(k) return self:GetAttribute(k) end
        local u, n = {}, type(_G.GetNumGroupMembers) == "function" and _G.GetNumGroupMembers() or 0
        if a("showRaid") and type(_G.IsInRaid) == "function" and _G.IsInRaid() then for i = 1, n do u[i] = "raid" .. i end
        elseif a("showSolo") or (a("showParty") and n > 0) then
            if a("showPlayer") then u[1] = "player" end
            for i = 1, math.max(0, n - 1) do u[#u + 1] = "party" .. i end
        end
        return u
    end
    function f._layout(self)
        if not self:IsShown() then return end
        local u = units(self)
        local start = tonumber(self:GetAttribute("startingIndex")) or 1
        local need = math.min(#u + (start <= 0 and 1 - start or 0), (self:GetAttribute("maxColumns") or 1) * (self:GetAttribute("unitsPerColumn") or 40))
        for i = 1, need do
            if not self:GetAttribute("child" .. i) then
                sa(self, "child" .. i, W.CreateFrame("Button", (self:GetName() or "Header") .. "UnitButton" .. i, self, self:GetAttribute("template")))
            end
        end
        local i = 1
        while self:GetAttribute("child" .. i) do
            local c, unit = self:GetAttribute("child" .. i), u[i]
            if c:GetAttribute("unit") ~= unit then c:SetAttribute("unit", unit); W.Run(c, "OnAttributeChanged", "unit", unit) end
            if unit or i <= need then c:Show() else c:Hide() end
            -- point TOP columns of unitsPerColumn, columns to the right (raid order = group order in the fake roster)
            local per, gap = self:GetAttribute("unitsPerColumn") or 40, math.abs(self:GetAttribute("yOffset") or 0)
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", self, "TOPLEFT", math.floor((i - 1) / per) * (c:GetWidth() + (self:GetAttribute("columnSpacing") or 0)), -((i - 1) % per) * (c:GetHeight() + gap))
            i = i + 1
        end
    end
    f.SetAttribute = function(self, k, v) sa(self, k, v); if not tostring(k):find("^child") then self:_layout() end end
    f.Show = function(self) sh(self); self:_layout() end
    f:RegisterEvent("GROUP_ROSTER_UPDATE")
    f:SetScript("OnEvent", function(self) self:_layout() end)
end
W.TEMPLATE = TEMPLATE

function W.CreateFrame(kind, name, parent, tmpl, id)
    if not KIND[kind] then error("CreateFrame: Unknown frame type '" .. tostring(kind) .. "'", 2) end
    if type(parent) == "string" then parent = _G[parent] end
    local f = newObj(kind, parent, name)
    if parent then table.insert(parent._children, f) end
    if kind == "EditBox" then
        f._fs = f:CreateFontString(nil, "ARTWORK", "ChatFontNormal"); f._fs:SetPoint("LEFT", 6, 0); f._fs:SetPoint("RIGHT", -6, 0); f._fs:SetWordWrap(false)
        f._fs:SetJustifyH("LEFT"); f._text = ""; f._editText = true
    end
    if kind == "GameTooltip" then f:Hide() end
    for t in tostring(tmpl or ""):gmatch("[^,%s]+") do
        local fn = TEMPLATE[t]
        if not fn then error("CreateFrame: unknown template '" .. t .. "' (add it to wow_frames.lua TEMPLATE if the client has it)", 2) end
        fn(f)
    end
    if id then f:SetID(id) end
    if f._scripts.OnLoad then safe(f._scripts.OnLoad, f) end
    return f
end

---------------------------------------------------------------- layout pass: resolve rects, fire OnSizeChanged like the client does
function W.Layout()
    for _ = 1, 4 do
        S.gen = S.gen + 1; S.dirty = false
        local changed = {}
        for _, o in ipairs(S.objects) do
            if not o._region and (o._scripts.OnSizeChanged or o._hooks.OnSizeChanged) then
                local r = o:__rect()
                local w, h = r and r.w or 0, r and r.h or 0
                if o._lastW ~= w or o._lastH ~= h then
                    local first = o._lastW == nil
                    o._lastW, o._lastH = w, h
                    if not first or w > 0 then changed[#changed + 1] = o end
                end
            end
        end
        for _, o in ipairs(changed) do local s = o:GetEffectiveScale(); W.Run(o, "OnSizeChanged", o._lastW / s, o._lastH / s) end
        if #changed == 0 and not S.dirty then break end
    end
    S.gen = S.gen + 1
end

---------------------------------------------------------------- install: globals the widgets need, timers, events
function W.install(opts)
    opts = opts or {}
    if S then for _, o in ipairs(S.objects) do if o._name and _G[o._name] == o then _G[o._name] = nil end end end -- a fresh client
    S = { objects = {}, errors = {}, forbidden = {}, seq = 0, evseq = 0, gen = 1, raise = 0, now = opts.now or 1796904000, uptime = 1000, timers = {},
        screenW = opts.screenW or 1920, screenH = opts.screenH or 1080, dirty = true }
    W.S = S
    local root = newObj("Frame", nil, nil); root._isRoot = true
    S.root = root
    local ui = W.CreateFrame("Frame", "UIParent", nil); ui:SetAllPoints(root)
    ui:SetScale(opts.uiScale or 1)
    S.ui = ui
    _G.WorldFrame = W.CreateFrame("Frame", "WorldFrame", nil); _G.WorldFrame:SetAllPoints(root)
    _G.CreateFrame = W.CreateFrame
    for name, size in pairs(FONTOBJ) do
        local fo = { _fsize = size, _font = "Fonts\\FRIZQT__.TTF", _name = name }
        _G[name] = setmetatable(fo, { __index = W.FontObj })
    end
    _G.CreateFont = function(name) local fo = setmetatable({ _fsize = 12, _font = "Fonts\\FRIZQT__.TTF", _name = name }, { __index = W.FontObj }); if name then _G[name] = fo end; return fo end
    _G.GetScreenWidth = function() return S.screenW / ui:GetEffectiveScale() end
    _G.GetScreenHeight = function() return S.screenH / ui:GetEffectiveScale() end
    _G.GetPhysicalScreenSize = function() return S.screenW, S.screenH end
    _G.GetCursorPosition = function() return S.screenW / 2, S.screenH / 2 end
    _G.GetTime = function() return S.uptime end
    _G.GetTimePreciseSec = _G.GetTime
    _G.time = function(t) if t then return os.time(t) end; return S.now end
    _G.date = function(f, t) return os.date(f, t or S.now) end
    _G.GetServerTime = function() return S.now end
    _G.debugprofilestop = function() return S.uptime * 1000 end
    _G.GetFramerate = function() return 60 end
    local function addTimer(d, fn, n, obj) local t = obj or {}; t._at = S.uptime + (tonumber(d) or 0); t._fn = fn; t._n = n; t._d = tonumber(d) or 0; S.timers[#S.timers + 1] = t; return t end
    local TimerM = { Cancel = function(t) t._cancelled = true end, IsCancelled = function(t) return t._cancelled or false end }
    _G.C_Timer = {
        After = function(d, fn) if type(fn) ~= "function" then error("C_Timer.After: callback must be a function", 2) end; addTimer(d, fn, 1) end,
        NewTimer = function(d, fn) return addTimer(d, fn, 1, setmetatable({}, { __index = TimerM })) end,
        NewTicker = function(d, fn, n) return addTimer(d, fn, n or math.huge, setmetatable({}, { __index = TimerM })) end,
    }
    _G.geterrorhandler = function() return S.handler end
    _G.seterrorhandler = function(h) S.handler = h end
    S.handler = function(e) report(e) end
    _G.UISpecialFrames, _G.SlashCmdList, _G.hash_SlashCmdList = {}, {}, {}
    _G.InCombatLockdown = function() return S.combat or false end
    _G.FauxScrollFrame_Update = function(sf, n, shown, h)
        sf._fauxN, sf._fauxShown = n, shown
        local c = sf:GetScrollChild(); if c then c:SetHeight(math.max(1, (n or 0) * (h or 16))) end
        if n and shown and n <= shown then sf.offset = 0 end
        if sf.ScrollBar then if n and shown and n > shown then sf.ScrollBar:Show() else sf.ScrollBar:Hide() end end
        return n and shown and n > shown
    end
    _G.FauxScrollFrame_GetOffset = function(sf) return sf.offset or 0 end
    _G.FauxScrollFrame_SetOffset = function(sf, o) sf.offset = o or 0 end
    _G.FauxScrollFrame_OnVerticalScroll = function(sf, v, h, fn) sf.offset = math.floor(v / h + 0.5); if fn then fn(sf) end end
    return W
end

W.FontObj = {}
function W.FontObj:SetFont(path, size, flags) self._font, self._fsize, self._flags = path, tonumber(size) or self._fsize, flags; return true end
function W.FontObj:GetFont() return self._font, self._fsize, self._flags or "" end
function W.FontObj:CopyFontObject(o) if type(o) == "string" then o = _G[o] end; if o then self._font, self._fsize, self._flags = o._font, o._fsize, o._flags end end
function W.FontObj:SetTextColor(r, g, b, a) self._tc = { r, g, b, a or 1 } end
function W.FontObj:GetTextColor() local c = self._tc or { 1, 1, 1, 1 }; return c[1], c[2], c[3], c[4] end
function W.FontObj:SetJustifyH() end
function W.FontObj:SetJustifyV() end
function W.FontObj:SetShadowColor() end
function W.FontObj:SetShadowOffset() end
function W.FontObj:SetSpacing() end
function W.FontObj:GetName() return self._name end
function W.FontObj:SetFontObject(o) self:CopyFontObject(o) end

-- deliver an event to every frame that registered it, in registration order (like the client); errors to the handler
function W.Fire(e, ...)
    local list = {}
    for _, f in ipairs(S.objects) do
        if f._events and f._events[e] and (f._scripts.OnEvent or f._hooks.OnEvent) then list[#list + 1] = f end
    end
    table.sort(list, function(a, b) return a._events[e] < b._events[e] end)
    for _, f in ipairs(list) do W.Run(f, "OnEvent", e, ...) end
    return #list
end
-- advance the clock: timers due run (in due order), then OnUpdate of visible frames, at most `step` seconds at a time
function W.Advance(sec, step)
    step = step or 0.1
    local left = sec or 0
    repeat
        local dt = math.min(step, left)
        left = left - dt
        S.uptime = S.uptime + dt; S.now = S.now + dt
        local due = {}
        for i = #S.timers, 1, -1 do
            local t = S.timers[i]
            if t._cancelled then table.remove(S.timers, i)
            elseif t._at <= S.uptime then due[#due + 1] = t end
        end
        table.sort(due, function(a, b) return a._at < b._at end)
        for _, t in ipairs(due) do
            t._n = t._n - 1
            if t._n <= 0 then for i, x in ipairs(S.timers) do if x == t then table.remove(S.timers, i); break end end else t._at = t._at + math.max(t._d, 0.001) end
            safe(t._fn, t)
        end
        for _, f in ipairs(S.objects) do
            if not f._region and (f._scripts.OnUpdate or f._hooks.OnUpdate) and f:IsVisible() then W.Run(f, "OnUpdate", dt) end
        end
    until left <= 0
    W.Layout()
end

return W
