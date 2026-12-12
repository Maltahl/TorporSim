-- TorporSim: the Dungeons & Raids page drawn as a dungeon journal (owner 2026-12-08; layout pattern only, no code/data/art from any
-- journal addon). A grid of image cards (Dungeons | Raids | PvP) over the old list page; a click opens the detail in the same pane:
-- header, "Checklist before you enter", tabs Map | Bosses | Quests. Card art comes from the game client at runtime (Journal.lua J.Art).
-- The old list still shows for item search, Favourites and the trophy/run focus. Models in Journal.lua; this file only draws.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local JV = {}
ns.JournalView = JV

local function st()
    local GD = ns.GD
    GD.state.jv = GD.state.jv or { kind = "dungeon", tab = "bosses", chains = {} }
    return GD.state.jv
end
local function now() return (_G.time or os.time)() end
local function call(f, ...) if type(f) == "function" then local ok, a = pcall(f, ...); if ok then return a end end end
local function firstFn(names) for _, n in ipairs(names) do if type(_G[n]) == "function" then return _G[n] end end end
local LFG_FN = { "ToggleLFGParentFrame", "PVEFrame_ToggleFrame", "ToggleLFDParentFrame" }
local PVP_FN = { "TogglePVPFrame", "TogglePVPUIFrame" }
local CHECK, QICON = "Interface\\RaidFrame\\ReadyCheck-Ready", "Interface\\GossipFrame\\AvailableQuestIcon"
local KIND_C = { dungeon = { 0.16, 0.12, 0.07 }, raid = { 0.22, 0.06, 0.05 }, pvp = { 0.06, 0.10, 0.20 } }

local function itemInfo(id)
    local f = (ns.Compat and ns.Compat.ItemInfo) or (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo -- Compat.lua: C_Item first
    local ok, n, _, q, _, _, _, _, _, _, tex
    if type(f) == "function" then ok, n, _, q, _, _, _, _, _, _, tex = pcall(f, id) end
    if not tex then
        local g = (_G.C_Item and _G.C_Item.GetItemIconByID) or _G.GetItemIcon
        tex = call(g, id)
        if _G.C_Item and _G.C_Item.RequestLoadItemDataByID then pcall(_G.C_Item.RequestLoadItemDataByID, id) end
    end
    return ok and n or nil, ok and q or nil, tex
end
local function gradient(t, c)
    t:SetTexture(ns.Theme.WHITE8)
    local top, bot = { c[1] * 1.6, c[2] * 1.6, c[3] * 1.6, 1 }, { c[1] * 0.4, c[2] * 0.4, c[3] * 0.4, 1 }
    if _G.CreateColor and not pcall(t.SetGradient, t, "VERTICAL", _G.CreateColor(bot[1], bot[2], bot[3], 1), _G.CreateColor(top[1], top[2], top[3], 1)) then
        pcall(t.SetGradientAlpha, t, "VERTICAL", bot[1], bot[2], bot[3], 1, top[1], top[2], top[3], 1)
    elseif not _G.CreateColor then pcall(t.SetGradientAlpha, t, "VERTICAL", bot[1], bot[2], bot[3], 1, top[1], top[2], top[3], 1) end
end
local function tip(owner, lines)
    local tt = _G.GameTooltip
    if not tt then return end
    tt:SetOwner(owner, "ANCHOR_RIGHT")
    for i, l in ipairs(lines) do if l and l ~= "" then if i == 1 then tt:AddLine(l, 1, 1, 1, true) else tt:AddLine(l, 0.6, 0.63, 0.68, true) end end end
    tt:Show()
end
-- a quest row's tooltip lines, built by appends (a nil in a table constructor would stop tip()'s ipairs)
function JV.QuestTipLines(q, qh, up, nm)
    local l = { q.n }
    if qh and qh.risk then l[#l + 1] = "|cffD92B2B" .. qh.risk .. "|r" end
    if up then l[#l + 1] = "Leads to a missing BiS pick: " .. tostring(nm or ("item " .. tostring(up.id))) .. " (" .. tostring(up.text) .. ")" end
    return l
end
local function hideTip() if _G.GameTooltip then _G.GameTooltip:Hide() end end
-- run fn; an error goes to TorporSimDB.errors (Diagnostics.lua) with its stack and the caller carries on (one bad card, not a blank page)
function JV.Try(what, fn, ...)
    local args, n = { ... }, select("#", ...)
    local ok, err = xpcall(function() return fn(unpack(args, 1, n)) end, function(e)
        local D = ns.Diagnostics
        local st = _G.debugstack and select(2, pcall(_G.debugstack, 2)) or debug.traceback()
        if D and D.Record then D.Record("TorporSim " .. what .. ": " .. tostring(e), st) end
        return e
    end)
    return ok, err
end
-- a frame's width, else its parent's, else `def` (0 before the first layout pass)
function JV.Width(f, def)
    local w = f and tonumber(f:GetWidth()) or 0
    if w < 50 and f and f.GetParent then local p = f:GetParent(); w = p and tonumber(p:GetWidth()) or 0 end
    return w >= 50 and w or def
end
local function later(fn) local C = _G.C_Timer; if C and C.After then C.After(0, fn) end end

---------------------------------------------------------------- grid cards
local function newCard(parent)
    local T = ns.Theme
    local c = T.Panel(parent, T.C.bg, T.C.border, "Button")
    c.grad = c:CreateTexture(nil, "BACKGROUND"); c.grad:SetPoint("TOPLEFT", 1, -1); c.grad:SetPoint("BOTTOMRIGHT", -1, 1)
    c.art = c:CreateTexture(nil, "ARTWORK"); c.art:SetPoint("TOPLEFT", 1, -1); c.art:SetPoint("BOTTOMRIGHT", -1, 1)
    local shade = T.Fill(c, { 0, 0, 0, 0.25 }, "ARTWORK"); shade:SetPoint("TOPLEFT", 1, -1); shade:SetPoint("BOTTOMRIGHT", -1, 1)
    c.strip = T.Fill(c, { 0, 0, 0, 0.7 }, "OVERLAY"); c.strip:SetPoint("TOPLEFT", 1, -1); c.strip:SetHeight(20)
    c.name = T.Heading(c, "", 12); c.name:SetPoint("TOPLEFT", 7, -4); c.name:SetWordWrap(false) -- strips hang on the text, never the other way
    c.strip:SetPoint("RIGHT", c.name, "RIGHT", 8, 0)
    c.bstrip = T.Fill(c, { 0, 0, 0, 0.7 }, "OVERLAY"); c.bstrip:SetPoint("BOTTOMLEFT", 1, 1); c.bstrip:SetHeight(18)
    c.lv = T.Text(c, "", T.C.white); c.lv:SetPoint("BOTTOMLEFT", 7, 4)
    c.bstrip:SetPoint("RIGHT", c.lv, "RIGHT", 8, 0)
    c.rstrip = T.Fill(c, { 0, 0, 0, 0.7 }, "OVERLAY"); c.rstrip:SetPoint("TOPRIGHT", -1, -1); c.rstrip:SetHeight(20)
    c.qtext = T.Text(c, "", T.C.white); c.qtext:SetPoint("TOPRIGHT", -6, -5); c.qtext:SetJustifyH("RIGHT")
    c.qicon = c:CreateTexture(nil, "OVERLAY"); c.qicon:SetSize(14, 14); c.qicon:SetPoint("RIGHT", c.qtext, "LEFT", -2, 0); c.qicon:SetTexture(QICON)
    c.check = c:CreateTexture(nil, "OVERLAY"); c.check:SetSize(14, 14); c.check:SetPoint("RIGHT", c.qicon, "LEFT", -2, 0); c.check:SetTexture(CHECK)
    c.rstrip:SetPoint("LEFT", c.check, "LEFT", -4, 0)
    c.csub = T.Text(c, "", T.C.white); c.csub:SetPoint("TOPRIGHT", -6, -23); c.csub:SetJustifyH("RIGHT") -- Call to Arms: "until ..." under the badge
    c.cbg = T.Fill(c, { 0, 0, 0, 0.7 }, "OVERLAY"); c.cbg:SetPoint("TOPLEFT", c.csub, "TOPLEFT", -5, 2); c.cbg:SetPoint("BOTTOMRIGHT", c.csub, "BOTTOMRIGHT", 5, -2)
    c.want = T.Text(c, "", T.C.gold); c.want:SetPoint("BOTTOMRIGHT", -6, 5); c.want:SetJustifyH("RIGHT")
    c.wbg = T.Fill(c, { 0, 0, 0, 0.7 }, "OVERLAY"); c.wbg:SetPoint("TOPLEFT", c.want, "TOPLEFT", -5, 3); c.wbg:SetPoint("BOTTOMRIGHT", c.want, "BOTTOMRIGHT", 5, -3)
    c.note = T.Text(c, "", T.C.white); c.note:SetPoint("TOPLEFT", 7, -25); c.note:SetPoint("RIGHT", -7, 0); c.note:SetJustifyH("LEFT"); c.note:SetJustifyV("TOP")
    if c.note.SetMaxLines then c.note:SetMaxLines(2) end
    c.nbg = T.Fill(c, { 0, 0, 0, 0.55 }, "OVERLAY"); c.nbg:SetPoint("TOPLEFT", c.note, "TOPLEFT", -6, 3); c.nbg:SetPoint("BOTTOMRIGHT", c.note, "BOTTOMRIGHT", 6, -3)
    c.tex = {} -- zone cards: the world map's art tiles (bindCard)
    local hl = T.Fill(c, { 1, 1, 1, 0.08 }, "HIGHLIGHT"); hl:SetAllPoints()
    c:SetScript("OnClick", function(self) if self.onClick then return self.onClick(self) end local s = st(); s.open, s.tab, s.boss, s.quest, s.chains = self.card.key, nil, nil, nil, {}; JV.Refresh(true) end)
    c:SetScript("OnEnter", function(self)
        local d = self.card
        if d.tip then return tip(self, d.tip) end
        local l = { d.name, d.inst and d.inst.d or nil, d.inst and d.inst.loc or nil }
        if d.wanted then l[#l + 1] = string.format("Your plan wants %d item(s) here, %d owned", d.wanted.total, d.wanted.have) end
        tip(self, l)
    end)
    c:SetScript("OnLeave", hideTip)
    return c
end
local function bindCard(c, d)
    local T, J = ns.Theme, ns.Journal
    c.card = d
    gradient(c.grad, KIND_C[d.kind] or KIND_C.dungeon)
    local okArt, art, _, asp = pcall(J.Art, d.artKey or (d.key == "honor" and "Honor" or d.name)) -- art never stops a card: no art = the gradient
    art = okArt and not d.tiles and art or nil
    c.art:SetTexture(nil)
    if art and pcall(c.art.SetTexture, c.art, art) then
        local cw, ch = tonumber(c:GetWidth()) or 0, tonumber(c:GetHeight()) or 0
        c.art:SetTexCoord(J.Crop(asp or 4 / 3, (cw > 0 and ch > 0) and cw / ch or 3.2)) -- the middle band of the loading screen
    end
    for _, t in ipairs(c.tex) do t:Hide() end
    local m = d.tiles
    if m then -- map art scaled to the card width; the middle band shows (each tile cropped to the card with tex coords)
        local cw, ch = (tonumber(c:GetWidth()) or 260) - 2, (tonumber(c:GetHeight()) or 90) - 2
        local sc = cw / m.w
        local y0 = math.max(0, (m.h * sc - ch) / 2)
        for i, file in ipairs(m.tiles) do
            local col, row = (i - 1) % m.cols, math.floor((i - 1) / m.cols)
            local tx0, ty0 = col * m.tw * sc, row * m.th * sc
            local tx1, ty1 = tx0 + m.tw * sc, ty0 + m.th * sc
            local vx0, vx1, vy0, vy1 = math.max(tx0, 0), math.min(tx1, cw), math.max(ty0, y0), math.min(ty1, y0 + ch)
            local t = c.tex[i] or c:CreateTexture(nil, "BACKGROUND", nil, 2)
            c.tex[i] = t
            if vx1 > vx0 and vy1 > vy0 then
                t:ClearAllPoints(); t:SetSize(vx1 - vx0, vy1 - vy0); t:SetPoint("TOPLEFT", 1 + vx0, -1 - (vy0 - y0))
                pcall(t.SetTexture, t, file)
                local w, h = tx1 - tx0, ty1 - ty0
                t:SetTexCoord((vx0 - tx0) / w, (vx1 - tx0) / w, (vy0 - ty0) / h, (vy1 - ty0) / h); t:Show()
            end
        end
    end
    c.name:SetWidth(0); c.name:SetText(d.name); c.name:SetWidth(math.min((tonumber(c.name:GetStringWidth()) or 200) + 2, (tonumber(c:GetWidth()) or 260) - 90))
    local lv = d.lv ~= "" and ("LV " .. d.lv) or ""
    local right, qi, ck = "", false, false
    if d.kind == "zone" then right = d.quests and (d.quests .. " quests") or ""; qi = d.quests and true or false
    elseif d.kind == "dungeon" then right = d.total > 0 and string.format("%d/%d quests", d.done, d.total) or "0 quests"; qi = true; ck = d.complete
    elseif d.kind == "raid" then right = d.bosses .. " Bosses"; if d.players then lv = d.players .. " players  " .. lv end
    elseif d.honor then right = d.honor.rank; lv = d.honor.hk and (d.honor.hk .. " honorable kills") or ""
    else lv = (d.size and (d.size .. "  ") or "") .. lv; right = d.cta or d.ctaNext or "" end
    c.lv:SetText(lv); c.bstrip:SetShown(lv ~= ""); c.lv:SetShown(lv ~= "")
    c.qtext:SetText(right); T.SetColor(c.qtext, d.cta and T.C.gold or T.C.white)
    if c.rstrip.SetVertexColor then if d.cta then c.rstrip:SetVertexColor(0.45, 0.25, 0.02, 0.92) else c.rstrip:SetVertexColor(0, 0, 0, 0.7) end end
    c.csub:SetText(d.ctaSub or ""); c.csub:SetShown(d.ctaSub and true or false); c.cbg:SetShown(d.ctaSub and true or false) c.qicon:SetShown(qi); c.check:SetShown(ck and true or false); c.rstrip:SetShown(right ~= "")
    c.rstrip:ClearAllPoints(); c.rstrip:SetPoint("TOPRIGHT", -1, -1); c.rstrip:SetHeight(20)
    c.rstrip:SetPoint("LEFT", ck and c.check or (qi and c.qicon or c.qtext), "LEFT", -4, 0)
    local w = d.wanted or (d.pvpWanted and d.pvpWanted.total > 0 and d.pvpWanted)
    local wt = ((w and string.format("%d/%d wanted", w.have, w.total) or "") .. (d.extra and ("  " .. d.extra) or "")):gsub("^%s+", "")
    c.want:SetText(wt); c.wbg:SetShown(wt ~= "")
    c.note:SetText(d.note or ""); c.note:SetShown(d.note and true or false); c.nbg:SetShown(d.note and true or false)
    c.onClick = d.onClick
end

JV.NewCard, JV.BindCard = newCard, bindCard -- Where.lua's "Where next" page draws the same cards

---------------------------------------------------------------- detail: pooled lines (icon, text, right text, sub line) and wrapped text
local function newLine(parent)
    local T = ns.Theme
    local b = _G.CreateFrame("Button", nil, parent)
    b.bg = T.Fill(b, { 1, 1, 1, 0.05 }, "BACKGROUND"); b.bg:SetAllPoints()
    b.sel = T.Fill(b, { T.C.gold[1], T.C.gold[2], T.C.gold[3], 0.14 }, "BACKGROUND"); b.sel:SetAllPoints()
    b.track = T.Fill(b, { 0, 0, 0, 0.6 }, "ARTWORK"); b.track:SetPoint("BOTTOMLEFT", 2, 2); b.track:SetPoint("BOTTOMRIGHT", -2, 2); b.track:SetHeight(4)
    b.bar = T.Fill(b, T.C.green, "OVERLAY"); b.bar:SetPoint("BOTTOMLEFT", 2, 2); b.bar:SetHeight(4)
    local hl = T.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    b.icon = T.Icon(b, 18); b.icon:SetPoint("LEFT", 2, 0)
    b.text = T.Text(b, ""); b.text:SetWordWrap(false); b.text:SetJustifyH("LEFT")
    b.right = T.Text(b, "", T.C.muted); b.right:SetPoint("RIGHT", -4, 0); b.right:SetJustifyH("RIGHT")
    b.sub = T.Text(b, "", T.C.muted); b.sub:SetWordWrap(false); b.sub:SetJustifyH("LEFT")
    b.font = b.text:GetFont(); b.subFont = b.sub:GetFont()
    b.btn = _G.CreateFrame("Button", nil, b); b.btn:SetSize(20, 20); b.btn:SetPoint("RIGHT", -4, 0)
    b.btn.tex = b.btn:CreateTexture(nil, "OVERLAY"); b.btn.tex:SetAllPoints()
    b:SetScript("OnClick", function(self) if self.spec.click then self.spec.click(self) end end)
    b:SetScript("OnEnter", function(self) if self.spec.enter then self.spec.enter(self) end end)
    b:SetScript("OnLeave", hideTip)
    b.btn:SetScript("OnClick", function(self) local s = self:GetParent().spec; if s.btnClick then s.btnClick() end end)
    b.btn:SetScript("OnEnter", function(self) local s = self:GetParent().spec; if s.btnTip then tip(self, s.btnTip) end end)
    b.btn:SetScript("OnLeave", hideTip)
    return b
end
-- spec: { x, y, w, h, icon, quality, portrait (creature display id), size (title pt), text, color, right, rightColor, sub, click, enter, sel,
-- btnTex, btnClick, btnTip, grey, bg (chip tint {r,g,b,a}), bar (0..1 progress along the bottom) }
local function bindLine(b, s)
    local T = ns.Theme
    b.spec = s
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", s.x, -s.y); b:SetSize(s.w, s.h)
    b.sel:SetShown(s.sel and true or false)
    if s.bg then b.bg:SetVertexColor(s.bg[1], s.bg[2], s.bg[3], s.bg[4] or 0.3); b.bg:Show() else b.bg:Hide() end
    b.track:SetShown(s.bar and true or false); b.bar:SetShown(s.bar and s.bar > 0 and true or false)
    if s.bar then b.bar:SetWidth(math.max(1, (s.w - 4) * math.min(1, s.bar))) end
    local ix = 4
    if s.icon or s.portrait then
        b.icon:Show(); b.icon:SetSize(s.h - 4, s.h - 4); b.icon:SetItem(s.icon, s.quality); b.icon.tex:SetDesaturated(s.grey and true or false); ix = s.h + 2
        local P = _G.SetPortraitTextureFromCreatureDisplayID
        if s.portrait and type(P) == "function" then pcall(P, b.icon.tex, s.portrait) end
    else b.icon:Hide() end
    local size = s.size or 10
    if b.font then pcall(b.text.SetFont, b.text, b.font, size, ""); pcall(b.sub.SetFont, b.sub, b.subFont or b.font, s.size and math.max(10, size - 2) or 10, "") end
    b.text:ClearAllPoints(); b.sub:ClearAllPoints()
    if s.sub then b.text:SetPoint("TOPLEFT", ix, -4); b.sub:SetPoint("TOPLEFT", ix, -(size + 8)); b.sub:SetPoint("RIGHT", -4, 0); b.sub:SetText(s.sub); b.sub:Show()
    else b.text:SetPoint("LEFT", ix, 0); b.sub:Hide() end
    b.text:SetPoint("RIGHT", b.right, "LEFT", -4, 0)
    b.text:SetText(s.text or ""); T.SetColor(b.text, s.color or T.C.text)
    b.right:ClearAllPoints(); b.right:SetPoint(s.sub and "TOPRIGHT" or "RIGHT", -(s.btnTex and 24 or 4), s.sub and -3 or 0)
    b.right:SetText(s.right or ""); T.SetColor(b.right, s.rightColor or T.C.muted)
    if s.btnTex then b.btn:Show(); b.btn.tex:SetTexture(s.btnTex) else b.btn:Hide() end
    b:SetAlpha(s.grey and 0.55 or 1)
    b:Show()
end

local newSquare -- PvP gear squares, defined with the PvP detail below
-- F159: a boss pin on the Map tab: accent edge (next boss), skull, check (killed this lockout), quest mark; shift-click pings the spot
local function newPin(parent)
    local T = ns.Theme
    local b = _G.CreateFrame("Button", nil, parent)
    b:SetSize(22, 22)
    b.edge = T.Fill(b, T.C.gold, "BACKGROUND"); b.edge:SetAllPoints()
    b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    b.check = b:CreateTexture(nil, "OVERLAY"); b.check:SetSize(14, 14); b.check:SetPoint("BOTTOMRIGHT", 4, -4); b.check:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    b.quest = b:CreateTexture(nil, "OVERLAY"); b.quest:SetSize(14, 14); b.quest:SetPoint("TOPRIGHT", 6, 6); b.quest:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon")
    b:SetScript("OnClick", function(self) if self.ping and _G.IsShiftKeyDown and _G.IsShiftKeyDown() then self.ping() end end)
    b:SetScript("OnEnter", function(self) tip(self, self.lines or {}) end)
    b:SetScript("OnLeave", hideTip)
    return b
end
local V -- the view: { f, grid, detail, ... }
local function pool(kind)
    local pk = kind .. (V.pk or "") -- "_g": the list pages' widgets on the grid's scroll child (V.body is swapped while they draw)
    V.pools[pk] = V.pools[pk] or { n = 0, list = {} }
    local p = V.pools[pk]
    p.n = p.n + 1
    local o = p.list[p.n]
    if not o then
        local T = ns.Theme
        if kind == "line" then o = newLine(V.body)
        elseif kind == "txt" then o = T.Text(V.body, ""); o:SetWordWrap(true); o:SetJustifyH("LEFT"); o:SetJustifyV("TOP")
        elseif kind == "head" then o = T.Heading(V.body, "", 12)
        elseif kind == "btn" then o = T.Button(V.body, "", 90, function(self) if self.fn then self.fn() end; JV.Refresh() end, false, 18)
        elseif kind == "tile" then o = V.body:CreateTexture(nil, "ARTWORK")
        elseif kind == "card" then o = newCard(V.gchild)
        elseif kind == "sq" then o = newSquare(V.body)
        elseif kind == "pin" then o = newPin(V.body)
        elseif kind == "band" then o = T.Section(V.gchild, "", 0, 0) end
        p.list[p.n] = o
    end
    o:Show()
    return o
end
local function resetPools(...)
    for _, k in ipairs({ ... }) do
        local p = V.pools[k]
        if p then for _, o in ipairs(p.list) do o:Hide(); if k == "band" then o.line:Hide() end end; p.n = 0 end
    end
end
local function line(s) bindLine(pool("line"), s); return s.y + s.h end
local function text(x, y, w, s, c, size)
    local fs = pool("txt")
    fs.font = fs.font or fs:GetFont()
    if fs.font then pcall(fs.SetFont, fs, fs.font, size or 12, "") end
    fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", x, -y); fs:SetWidth(w); fs:SetText(s or ""); ns.Theme.SetColor(fs, c or ns.Theme.C.text)
    return y + math.max(12, (tonumber(fs:GetStringHeight()) or 12)) + 4
end
local function head(x, y, s, size)
    local h = pool("head")
    pcall(h.SetFont, h, ns.Theme.FONT_HEAD, size or 12, ""); ns.Theme.SetColor(h, ns.Theme.C.gold)
    h:ClearAllPoints(); h:SetPoint("TOPLEFT", x, -y); h:SetText(s)
    return y + (size or 12) + 6
end
local function button(x, y, label, w, fn)
    local b = pool("btn")
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -y); b:SetSize(w, 18); b:SetText(label); b.fn, b.tip = fn, nil
    return b
end

-- the same table parts (pooled lines, text, buttons, art tiles) on another page's scroll child (the Drop list's table): its own pools.
-- refresh() runs after a button click. -> { line(spec), text(x, y, w, s, c, size), button(x, y, label, w, fn), tile(x, y, w, h, name), reset() }
function JV.Canvas(body, refresh)
    local T = ns.Theme
    local c = { body = body, pools = {} }
    local function get(kind, make)
        local p = c.pools[kind] or { n = 0, list = {} }
        c.pools[kind] = p
        p.n = p.n + 1
        local o = p.list[p.n] or make()
        p.list[p.n] = o
        o:Show()
        return o
    end
    function c.reset() for _, p in pairs(c.pools) do for _, o in ipairs(p.list) do o:Hide() end; p.n = 0 end end
    function c.line(spec) bindLine(get("line", function() return newLine(body) end), spec); return spec.y + spec.h end
    function c.text(x, y, w, s, col, size)
        local fs = get("txt", function() local f = T.Text(body, ""); f:SetWordWrap(false); f:SetJustifyH("LEFT"); return f end)
        fs.font = fs.font or fs:GetFont()
        if fs.font then pcall(fs.SetFont, fs, fs.font, size or 11, "") end
        fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", x, -y); fs:SetWidth(w); fs:SetText(s or ""); T.SetColor(fs, col or T.C.text)
        return fs
    end
    function c.button(x, y, label, w, fn)
        local b = get("btn", function() return T.Button(body, "", 90, function(self) if self.fn then self.fn() end; if refresh then refresh() end end, false, 18) end)
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -y); b:SetSize(w, 18); b:SetText(label); b.fn, b.tip = fn, nil
        return b
    end
    -- the Dungeons table's banner strip: the instance's journal art cropped to the tile, else a dark tile
    function c.tile(x, y, w, h, name)
        local t = get("tile", function() return body:CreateTexture(nil, "ARTWORK") end)
        local J = ns.Journal
        t:ClearAllPoints(); t:SetSize(w, h); t:SetPoint("TOPLEFT", x, -y)
        local okA, art, _, asp = pcall(J and J.Art or error, name)
        if okA and art and pcall(t.SetTexture, t, art) then t:SetTexCoord(J.Crop(asp or 4 / 3, w / h))
        else pcall(t.SetColorTexture, t, 0.16, 0.12, 0.07, 1); t:SetTexCoord(0, 1, 0, 1) end
        return t
    end
    return c
end

---------------------------------------------------------------- detail tabs
local function wantedModel()
    local P = ns.Panels
    local p = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.plan
    if not (P and P.DropModel and P.DropEnv and p) then return nil end
    local ok, m = pcall(P.DropModel, p, P.DropEnv())
    return ok and m or nil
end
local function hideOwned() local u = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.ui; return type(u) == "table" and u.hideOwned end

local function lootLine(x, y, w, l, ww)
    local T, J = ns.Theme, ns.Journal
    local name, q, tex = itemInfo(l.id)
    local wt = ns.Wanted and ns.Wanted(l.id)
    local owned = ww and ww.owned
    local up = J.Upgrade(l.id)
    local parts = { l.s or (wt and ns.SlotName and ns.SlotName(wt.slot)) or "" }
    if wt and wt.rank then parts[#parts + 1] = "#" .. wt.rank .. " in your plan" end -- the plan's order for that slot, not a PvP rank
    if up then parts[#parts + 1] = J.UpText(up) end
    local p0, n0 = J.DropPct(l, ns.GD.Data())
    local pt = p0 and ((string.format("%.1f", p0):gsub("%.0$", "")) .. "%") or nil
    local right, rc = pt or "", T.C.muted -- drop chance right-aligned, the sample size in the tooltip
    if wt then right, rc = string.format("%.1f EP", wt.ep) .. (pt and ("  |cff9aa0ad" .. pt .. "|r") or ""), T.C.gold end
    local label = (J.IsFav(l.id) and "* " or "") .. (owned and "|cff808080" or "") .. (name or l.n or ("item " .. l.id)) .. (owned and " (owned)|r" or "")
    return line({ x = x, y = y, w = w, h = 30, icon = tex, quality = q, text = label, color = owned and T.C.muted or T.QualityColor(q or 1),
        sub = table.concat(parts, " \194\183 "), right = right, rightColor = rc, grey = owned,
        click = function() local sh, ct = _G.IsShiftKeyDown, _G.IsControlKeyDown; J.Click(l.id, sh and sh(), ct and ct()); JV.Refresh() end,
        enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. l.id)
            if pt then tt:AddLine("Drop " .. pt .. (n0 and (" (seen " .. n0 .. " times)") or ""), 0.6, 0.63, 0.68) end; tt:Show() end) end end })
end
local PROF_ICON = { Tailoring = "Interface\\Icons\\Trade_Tailoring", Blacksmithing = "Interface\\Icons\\Trade_BlackSmithing",
    Leatherworking = "Interface\\Icons\\Trade_LeatherWorking", Enchanting = "Interface\\Icons\\Trade_Engraving", Alchemy = "Interface\\Icons\\Trade_Alchemy",
    Engineering = "Interface\\Icons\\Trade_Engineering", Cooking = "Interface\\Icons\\INV_Misc_Food_15", ["First Aid"] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
    Jewelcrafting = "Interface\\Icons\\INV_Misc_Gem_01" }
local function pctText(p) return p and ((string.format("%.1f", p):gsub("%.0$", "")) .. "%") or nil end
-- recipes in a boss's loot, grouped by profession (yours first): heading per profession, then icon, name, what it makes, drop %, Learned/Can learn tag
local function recipeList(x, y, w, recs)
    local T, J, GD = ns.Theme, ns.Journal, ns.GD
    local C = ns.Crafts
    local known, skills = {}, {}
    if C and C.Known then local okc, k, sk = pcall(C.Known); if okc then known, skills = k or {}, sk or {} end end
    local jf = GD.state.jf or {}
    GD.state.jf = jf
    local hb = button(x, y, jf.hideRecipes and "Show all professions" or "Hide recipes for other professions", 220, function() jf.hideRecipes = not jf.hideRecipes or nil end)
    hb.tip = "Recipes for professions this character does not have"
    y = y + 24
    local by, profs = {}, {}
    for _, r in ipairs(recs) do
        local p = r.r.prof or "Other"
        if not by[p] then by[p] = {}; profs[#profs + 1] = p end
        table.insert(by[p], r)
    end
    table.sort(profs, function(a, b) local ma, mb = skills[a] and 0 or 1, skills[b] and 0 or 1; if ma ~= mb then return ma < mb end return a < b end)
    local d = GD.Data() or {}
    for _, p in ipairs(profs) do
        if not (jf.hideRecipes and not skills[p]) then
            y = line({ x = x, y = y, w = w, h = 22, icon = PROF_ICON[p] or "Interface\\Icons\\INV_Scroll_03", text = p .. " (" .. #by[p] .. ")",
                right = skills[p] and ("your skill " .. tostring(skills[p].skill or "?")) or nil, color = T.C.gold, size = 12 }) + 2
            for _, r in ipairs(by[p]) do
                local l = r.l
                local name, q, tex = itemInfo(l.id)
                local makes = r.r.rec and r.r.rec.i and (itemInfo(r.r.rec.i) or r.r.rec.n) or (r.r.rec and r.r.rec.n)
                local tag, kind = J.RecipeTag(r.r, known, skills)
                local p0, n0 = J.DropPct(l, d)
                local tc = kind == "learned" and "|cff4cc26a" or (kind == "can" and "|cffF0B938" or "|cff9aa0ad")
                y = line({ x = x, y = y, w = w, h = 30, icon = tex, quality = q, text = name or l.n or ("item " .. l.id), color = T.QualityColor(q or 1), grey = kind == "other",
                    sub = (makes and ("Makes " .. makes .. "  ") or "") .. tc .. tag .. "|r", right = pctText(p0), rightColor = T.C.muted,
                    click = function() local sh, ct = _G.IsShiftKeyDown, _G.IsControlKeyDown; J.Click(l.id, sh and sh(), ct and ct()); JV.Refresh() end,
                    enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. l.id)
                        if p0 then tt:AddLine(string.format("Drop %s%s", pctText(p0), n0 and (" (seen " .. n0 .. " times)") or ""), 0.6, 0.63, 0.68) end; tt:Show() end) end end }) + 2
            end
        end
    end
    return y
end

-- "Raids open in 1d 00h 13m" until WoW: Forever's raids open (J.RaidOpenAt: calendar event, else J.RAID_OPEN), then "Raid reset in ..."
local function cd(sec)
    sec = math.max(0, math.floor(sec))
    return string.format("%dd %02dh %02dm", math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60))
end
local function raidCal()
    local out = {}
    local U = ns.Updates -- the guild site's events ("Raids open on Forever")
    local okc, site = pcall(function() return U and U.SiteEvents and U.SiteEvents() end)
    for _, l in ipairs({ type(_G.TorporSimDB) == "table" and _G.TorporSimDB.calendar or {}, okc and site or {} }) do
        for _, e in ipairs(type(l) == "table" and l or {}) do out[#out + 1] = e end
    end
    return out
end
function JV.RaidOpen() local at = ns.Journal.RaidOpenAt(raidCal()); return at, now() < at end
-- name: the raid (your own lockout's reset when you are saved there); the client's weekly reset, else the estimate marked unconfirmed
function JV.RaidClock(name)
    local at, closed = JV.RaidOpen()
    if closed then return "Raids open in " .. cd(at - now()) .. "  (" .. (_G.date or os.date)("%a %d %b %H:%M", at) .. " your time)" end
    local J = ns.Journal
    return J.ResetText(J.ResetIn(name or "", now()))
end
-- the short reset line on a raid card: "Reset 3d 04h" (+ the unconfirmed marker when only the estimate is known)
function JV.ResetShort(name)
    local J, T = ns.Journal, ns.Theme
    local sec, src = J.ResetIn(name or "", now())
    return T.Unconfirmed("Reset " .. ns.GD.Dur(sec), src ~= "estimate")
end
-- F052: "3 looking" on a dungeon or raid card, from the LFG chat bulletin (memory only; nothing while the bulletin is off)
function JV.Looking(name)
    local LF = ns.LFG
    local n = LF and LF.Count and LF.Count(name) or 0
    return n > 0 and string.format("%.0f looking", n) or nil
end
-- the card's note appended to its extra text, a click-through for Shift-click (Guild > Chat > Groups, filtered to the dungeon)
function JV.AddLooking(c)
    local t = c.name and JV.Looking(c.name)
    if not t then return end
    c.extra = (c.extra and c.extra ~= "") and (c.extra .. "  " .. t) or t
    local name = c.name
    c.tip = c.tip or { name, c.inst and c.inst.d or nil, c.inst and c.inst.loc or nil }
    table.insert(c.tip, t .. " in the LFG chat. Shift-click: open Guild > Chat > Groups for it")
    c.onClick = function(self)
        if _G.IsShiftKeyDown and _G.IsShiftKeyDown() and ns.LFG and ns.LFG.openView and ns.LFG.openView(name) then return end
        local s = st(); s.open, s.tab, s.boss, s.quest, s.chains = self.card.key, nil, nil, nil, {}; JV.Refresh(true)
    end
end
-- the raid's facts under the checklist: one line each, 'not known yet' muted, unconfirmed ones marked (Journal.RaidFacts)
function JV.RaidFactLines(c, y, W)
    local T, J, GD = ns.Theme, ns.Journal, ns.GD
    local d = GD.Data()
    y = head(0, y, "Raid facts", 11)
    local rows = J.RaidFacts(c.name, d and d.raids)
    table.insert(rows, 2, { label = "Reset", text = JV.RaidClock(c.name) })
    for _, r in ipairs(rows) do
        local v = r.text
        if r.v ~= nil then v = T.Unconfirmed(v, r.v) end
        y = text(0, y, W, T.Hex("gold", r.label .. ":") .. "  " .. (r.missing and T.Hex("muted", v) or v), T.C.text, 11)
    end
    return y + 4
end

local SKULL = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
-- F224: your kills of one boss (Journal.lua kill log): one folded line, a click opens the last kills with group and drops
local function killLog(x, y, w, k)
    if not k then return y end
    local T, J, s = ns.Theme, ns.Journal, st()
    local open = s.kills == true
    y = line({ x = x, y = y, w = w, h = 22, size = 12, color = T.C.gold, click = function() s.kills = not open; JV.Refresh() end,
        text = string.format("%s Your kills: %d   fastest %s", open and "-" or "+", k.n or 0, k.fastest and J.Clock(k.fastest) or "-") }) + 2
    if not open then return y + 4 end
    for _, r in ipairs(k.recent or {}) do
        y = text(x + 12, y, w - 12, (_G.date or os.date)("%d %b %H:%M", r.at or 0) .. "   " .. (r.secs and J.Clock(r.secs) or "-") .. "   " .. (r.group or ""), T.C.muted, 11)
        if r.drops then y = text(x + 24, y - 2, w - 24, r.drops, T.C.text, 11) end
    end
    return y + 6
end
-- 4.20 (Reminders.lua): the boss's Undermine coin line and the quest items you still need from it, by boss name
function JV.BossReminders(name, instName)
    local RM = ns.Reminders
    local ok, out = pcall(function()
        local npc = RM and RM.NpcByName(name, instName)
        local t = {}
        if not npc then return t end
        local c = RM.CoinLine(npc)
        if c then t[#t + 1] = c end
        for _, m in ipairs(RM.Missing(npc)) do t[#t + 1] = RM.QuestText(m) end
        return t
    end)
    return ok and out or {}
end
local function bossesTab(c, y, W)
    local T, J, GD = ns.Theme, ns.Journal, ns.GD
    local s, inst = st(), c.inst
    local ej = {}
    for _, b in ipairs(J.EJBosses(inst.n) or {}) do ej[b.name:lower()] = b end
    local w = c.wanted
    local LW = 170
    -- left: Wanted (the old per-dungeon drop list) when the plan wants something here, then the bosses
    local ly = y
    if w then ly = line({ x = 0, y = ly, w = LW, h = 26, icon = "Interface\\Icons\\INV_Misc_Note_01", text = "Wanted from here", color = T.C.gold,
        right = string.format("%d/%d", w.have, w.total), rightColor = T.C.gold, sel = s.boss == "wanted", click = function() s.boss = "wanted"; JV.Refresh() end }) + 2 end
    local jf = GD.state.jf or {}
    local okc, _, class = pcall(_G.UnitClass, "player")
    local f = { usable = jf.usable, slot = jf.slot, class = okc and class or "WARRIOR" }
    local from = J.Since(inst, now())
    if s.boss ~= "wanted" and not (inst.b or {})[tonumber(s.boss) or 0] then s.boss = (#(inst.b or {}) > 0) and 1 or (w and "wanted" or nil) end
    for i, b in ipairs(inst.b or {}) do
        local e = ej[(b.n or ""):lower()]
        local wb = w and w.bosses[(b.n or ""):lower()]
        local killed = J.Killed(inst.n, b.n, from)
        local kl = J.BossKills(e and e.enc, b.n)
        local disp = not (e and e.icon) and (e and e.display or J.BossDisplay(b.n)) or nil
        ly = line({ x = 0, y = ly, w = LW, h = 30, icon = e and e.icon or (not disp and SKULL or nil), portrait = disp, text = (killed and "|cff4cc26a+|r " or "") .. b.n, size = 11,
            right = (wb and ("|cffF0B938" .. (wb.total - wb.have) .. "w|r ") or "") .. (kl and ("|cff9AA0AD" .. kl.n .. "x|r ") or "") .. (b.lv and ("lv " .. b.lv) or ""), sel = s.boss == i,
            click = function() s.boss = i; JV.Refresh() end, enter = function(self) local d = GD.Data(); local t = { b.n, d and d.lore and d.lore.bosses and d.lore.bosses[b.n] or "", killed and "Killed this lockout" or "" }
                for _, l in ipairs(JV.BossReminders(b.n, inst.n)) do t[#t + 1] = l end -- "" rows are skipped by tip(): no holes before these
                tip(self, t) end }) + 2
    end
    -- right: the selected boss and its loot (Usable/Slot filters apply), or the wanted list
    local x, rw, ry = LW + 10, W - LW - 10, y
    if s.boss == "wanted" and w then
        ry = head(x, ry, "Wanted from " .. inst.n)
        ry = text(x, ry, rw, string.format("%d of %d owned. EP and rank from your imported plan.", w.have, w.total), T.C.muted)
        local ho = hideOwned()
        for _, b in ipairs(inst.b or {}) do
            local wb = w.bosses[(b.n or ""):lower()]
            if wb then
                ry = text(x, ry, rw, b.n, T.C.gold)
                for id, it in pairs(wb.items) do if not (ho and it.owned) then ry = lootLine(x, ry, rw, { id = id }, it) + 2 end end
            end
        end
        return math.max(ly, ry)
    end
    local b = (inst.b or {})[tonumber(s.boss) or 0]
    local e0 = b and ej[(b.n or ""):lower()]
    if not b then return math.max(ly, text(x, ry, rw, "No boss list for this one yet.", T.C.muted)) end
    if c.kind == "raid" and #(b.l or {}) == 0 then
        local at, closed = JV.RaidOpen()
        if closed then
            ry = line({ x = x, y = ry, w = rw, h = 60, icon = e0 and e0.icon or SKULL, size = 15, text = b.n, color = T.C.gold, sub = "Raids open in " .. cd(at - now()) }) + 6
            return math.max(ly, text(x, ry, rw, "Loot shows here once the raids open (" .. (_G.date or os.date)("%A %d %B %H:%M", at) .. ", your time) and the guild has seen it drop.", T.C.muted, 12))
        end
    end
    local items = {}
    for _, l in ipairs(b.l or {}) do if J.Match(l, f) then items[#items + 1] = l end end
    local e = ej[(b.n or ""):lower()]
    local disp = not (e and e.icon) and (e and e.display or J.BossDisplay(b.n)) or nil
    ry = line({ x = x, y = ry, w = rw, h = 60, icon = e and e.icon or (not disp and SKULL or nil), portrait = disp, size = 15, text = b.n, color = T.C.gold,
        sub = (#(b.l or {}) == 0 and "No loot data for this boss yet" or string.format("Can drop %d items%s", #b.l, #items < #b.l and string.format(" (%d shown by your filters)", #items) or ""))
            .. (b.lv and ("   -   level " .. b.lv) or "") }) + 6
    ry = killLog(x, ry, rw, J.BossKills(e and e.enc, b.n))
    local ho, wb = hideOwned(), w and w.bosses[(b.n or ""):lower()]
    -- recipes (Pattern:, Plans: ...) get their own area: a right column when wide, else a collapsible section under the gear
    local gear, recs = {}, {}
    for _, l in ipairs(items) do
        local r = J.Recipe(l.id, itemInfo(l.id), nil, l.s) or J.Recipe(l.id, l.n)
        if r then recs[#recs + 1] = { r = r, l = l } else gear[#gear + 1] = l end
    end
    local wide = #recs > 0 and #gear > 0 and rw >= 560
    local gw = wide and math.floor(rw * 0.52) or rw
    local gy = ry
    if wide then gy = head(x, gy, "Gear", 12) end
    for _, l in ipairs(gear) do
        local it = wb and wb.items[l.id]
        if not (ho and it and it.owned) then gy = lootLine(x, gy, gw, l, it) + 2 end
    end
    if #recs > 0 then
        if wide then
            local rx = x + gw + 10
            local yy = head(rx, ry, "Recipes (" .. #recs .. ")", 12)
            gy = math.max(gy, recipeList(rx, yy, rw - gw - 10, recs))
        else
            local open = s.recipes ~= false
            gy = line({ x = x, y = gy + 4, w = rw, h = 22, text = (open and "- " or "+ ") .. "Recipes (" .. #recs .. ")", color = T.C.gold, size = 12,
                click = function() s.recipes = not open; JV.Refresh() end }) + 2
            if open then gy = recipeList(x, gy, rw, recs) end
        end
    end
    return math.max(ly, gy)
end

local function share(q)
    local C = _G.C_QuestLog
    local idx = call(C and C.GetLogIndexForQuestID or _G.GetQuestLogIndexByID, q.id)
    if not idx then return end
    if C and C.SetSelectedQuest then pcall(C.SetSelectedQuest, q.id) else call(_G.SelectQuestLogEntry, idx) end
    call(_G.QuestLogPushQuest)
end
local function watch(inst)
    local C = _G.C_QuestLog
    for _, q in ipairs(inst.q or {}) do
        local idx = call(C and C.GetLogIndexForQuestID or _G.GetQuestLogIndexByID, q.id)
        if idx and idx > 0 then
            if C and C.AddQuestWatch then pcall(C.AddQuestWatch, q.id) else call(_G.AddQuestWatch, idx) end
        end
    end
end
-- Track: watch the quests in your log and point the arrow at the next pick-up (or the entrance); -> the target or nil
function JV.Track(inst)
    watch(inst)
    local pt = ns.Journal.TrackTarget(inst)
    if pt and ns.Way and ns.Way.Set then pcall(ns.Way.Set, { pt }) end
    return pt
end
-- Show on Map: our pin + arrow (Way.Set, which also sets the client's user waypoint) and the world map opened at that zone
function JV.ShowOnMap(pt)
    if type(pt) ~= "table" then return false end
    if ns.Way and ns.Way.Set then pcall(ns.Way.Set, { pt }) end
    if _G.InCombatLockdown and _G.InCombatLockdown() then return false end
    if ns.Pad and ns.Pad.StandDown("world map") then return false end -- F218: the waypoint above is set; the map is not opened in the gamepad style
    local map = ns.Way and ns.Way.MapID and select(2, pcall(ns.Way.MapID, pt)) or pt.map
    map = tonumber(map) or tonumber(pt.map)
    local F = _G.WorldMapFrame
    if type(_G.OpenWorldMap) == "function" and pcall(_G.OpenWorldMap, map) then return true end
    if F then
        if not (F.IsShown and F:IsShown()) then
            if type(_G.ToggleWorldMap) == "function" then pcall(_G.ToggleWorldMap) elseif F.Show then pcall(F.Show, F) end
        end
        if map and F.SetMapID then pcall(F.SetMapID, F, map) end
        return true
    end
    return false
end
local Q_ICON = { done = CHECK, log = "Interface\\GossipFrame\\ActiveQuestIcon", todo = QICON }
local CHAIN_ICON = "Interface\\Icons\\INV_Misc_Note_02"

-- "Celebras the Redeemed, Maraudon (52.5, 36.9)": coordinates only when the data has real ones
local function where(p)
    if type(p) ~= "table" then return nil end
    return tostring(p[1]) .. (p[2] and (", " .. tostring(p[2])) or "") .. (ns.Journal.HasCoords(p) and string.format(" (%.1f, %.1f)", p[3], p[4]) or "")
end

-- one quest's detail (an instance quest or a chain step): title, level, note in blue, Objective, Required items, Starts at, Turn in,
-- Needs first, Notes, Share. onChain = show the chain under the quest (long prerequisite lists collapse to it)
local function questDetail(x, ry, rw, q, inst, d, onChain)
    local T, J = ns.Theme, ns.Journal
    ry = head(x, ry, q.n or "?", 15)
    local lv = q.m or q.lv
    local tag = J.ClassTag(q)
    ry = text(x, ry, rw, (lv and ("Available from Level " .. lv) or "") .. (q.lv and q.m and ("   -   quest level " .. q.lv) or "")
        .. (tag and ("   -   |cffF0B938" .. tag .. "|r") or ""), T.C.muted, 12)
    local note = type(d.qgist) == "table" and d.qgist[q.id]
    if note then ry = text(x, ry, rw, note, T.C.blue, 12) end
    -- quest help (F230): no longer offered / not on Forever yet, then the reputation and profession it needs (green met, red not)
    local qh = J.QuestHelp(q)
    if qh.closed then ry = text(x, ry, rw, "No longer offered: " .. tostring(qh.closedBy) .. " closed it", T.C.muted, 12)
    elseif qh.notOffered then ry = text(x, ry, rw, "Not offered on WoW Forever yet", T.C.muted, 12) end
    for _, r in ipairs({ qh.rep or false, qh.skill or false }) do if r then ry = text(x, ry, rw, r.text, r.met and T.C.green or T.C.red, 12) end end
    if q.o then ry = head(x, ry + 2, "Objective", 12); ry = text(x, ry, rw, q.o, nil, 12) end
    if type(q.d) == "table" and #q.d > 0 then
        ry = head(x, ry + 2, "Required items", 12)
        for k, id in ipairs(q.d) do
            local _, qq, tex = itemInfo(id)
            line({ x = x + (k - 1) * 40, y = ry, w = 36, h = 36, icon = tex, quality = qq,
                enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. id); tt:Show() end) end end })
        end
        ry = ry + 42
    end
    local sp = J.QuestPoint(q.s, (q.n or "?") .. ": " .. tostring(type(q.s) == "table" and q.s[1] or ""))
    local who = where(q.s) or q.npc -- one line: the start point, else the journal's text (never both)
    if who then
        ry = head(x, ry + 2, "Starts at", 12)
        ry = text(x, ry, rw, who .. (q.z and not q.s and ("\n" .. q.z) or ""), nil, 12)
        if sp then local b = button(x, ry, "Show on Map", 110, function() JV.ShowOnMap(sp) end); b.tip = "Open the world map with a pin and the arrow on it"; ry = ry + 24 end
    end
    local tw = where(q.t) or q.tn
    if tw then ry = head(x, ry + 2, "Turn in", 12); ry = text(x, ry, rw, tostring(tw), nil, 12) end
    local req = type(q.pre) == "table" and q.pre or {}
    if #req > 3 and onChain then -- a long chain: one line and the chain under the quest
        local ndone = 0
        for _, r in ipairs(req) do if J.QuestStatus(r) == "done" then ndone = ndone + 1 end end
        ry = head(x, ry + 2, "Needs first", 12)
        ry = text(x, ry, rw, string.format("%d earlier steps of the chain (%d done)", #req, ndone), nil, 12)
        button(x, ry, "Show chain", 100, onChain); ry = ry + 24
    elseif #req > 0 then
        local parts = {}
        for i, r in ipairs(req) do parts[#parts + 1] = J.QuestName(inst, r, q, i) .. (J.QuestStatus(r) == "done" and " (done)" or " (not done)") end
        ry = head(x, ry + 2, "Needs first", 12); ry = text(x, ry, rw, table.concat(parts, "\n"), nil, 12)
    end
    local st0 = type(d.qstart) == "table" and d.qstart[q.id]
    local notes = q.note or (st0 and tostring(st0[2] or st0[1] or ""))
    if notes then ry = head(x, ry + 2, "Notes", 12); ry = text(x, ry, rw, notes, nil, 12) end
    local bx = x
    if J.QuestStatus(q.id) == "log" and type(_G.QuestLogPushQuest) == "function" then
        local b = button(x, ry + 2, "Share", 80, function() share(q) end); b.tip = "Share this quest with your party"; bx = x + 88
    end
    local door = J.QuestInside(q) and J.Entrance(inst)
    if door and ns.Way and ns.Way.Set then -- F062: a quest down inside: go to the dungeon door
        local gb = button(bx, ry + 2, "Go to door", 90, function() pcall(ns.Way.Set, { door }) end); gb.tip = "Pin the dungeon entrance; this quest is picked up or handed in inside"
        bx = bx + 96
    end
    if J.QuestStatus(q.id) ~= "done" then -- hide a quest you will not do: out of the list and the counts (F230)
        local hb = button(bx, ry + 2, qh.hidden and "Show quest" or "Hide quest", 90, function() J.ToggleHidden(q.id) end)
        hb.tip = qh.hidden and "List and count this quest again" or "Leave this quest out of the list and the counts (it shows while in your log)"
    end
    ry = ry + 26
    return ry
end

-- the party quest grid (F227): quests down the side, you and your party across; words, as the font has no tick glyphs
local CELL = { on = "on it", ready = "ready", done = "done", pick = "pick up", ["not"] = "-", unknown = "?" }
local CELL_COLOR = { on = "gold", ready = "green", done = "green", pick = "white", ["not"] = "muted", unknown = "muted" }
function JV.PartyGrid(c, y, W, inst, qs)
    local T, PQ = ns.Theme, ns.PartyQuests
    PQ.OnGridDrawn(inst) -- asks the group when the option is on (rate limited, never in combat)
    local g = PQ.Grid(inst)
    local nameW = math.min(250, math.floor(W * 0.4))
    local colW = math.max(48, math.floor((W - nameW - 4) / math.max(1, #g.members)))
    local status = PQ.Status()
    if status == "no" then
        y = text(0, y, W, "Consent is off (Settings > Privacy or /tsim comms partyquests on): other members show only what the game tells (on it) or ?.", T.C.muted, 11)
    elseif status ~= "on" then
        y = text(0, y, W, status == "unanswered" and "Waiting for your Yes or No (the question shows out of combat and outside instances). Other members show only what the game tells (on it) or ?."
            or "Sharing is off: other members show only what the game tells (on it) or ?. Turn it on to ask your party and answer them (dungeon quest states, party only).", T.C.muted, 11)
        if status == "off" then
            local sb = button(0, y, "Turn on sharing", 120, function() if ns.Settings then ns.Settings.Set("partyQuestGrid", true) end; JV.Refresh() end)
            sb.tip = "Sets Party quest grid in Settings; asks once for your Yes"
            y = y + 24
        end
    end
    if #g.members < 2 then y = text(0, y, W, "You are not in a party: only your own column.", T.C.muted, 11) end
    for i, m in ipairs(g.members) do text(nameW + (i - 1) * colW, y, colW - 2, tostring(m.name):sub(1, 9), T.C.gold, 11) end
    y = y + 18
    for _, r in ipairs(g.rows) do
        text(0, y, nameW - 4, (r.name or "?") .. (r.share and "  (you can share)" or ""), T.C.white, 11)
        for i, cell in ipairs(r.cells) do text(nameW + (i - 1) * colW, y, colW - 2, CELL[cell] or "?", T.C[CELL_COLOR[cell] or "muted"] or T.C.muted, 11) end
        y = y + 18
    end
    return y
end
local function questsTab(c, y, W)
    local T, J, GD = ns.Theme, ns.Journal, ns.GD
    local s, inst, d = st(), c.inst, GD.Data() or {}
    local qs = J.Quests(inst)
    local hidden = 0 -- other classes' quests (the ones you hid are counted apart)
    for _, q in ipairs(inst.q or {}) do if not J.QuestVisible(q) then hidden = hidden + 1 end end
    local done, n = J.QuestCount(inst)
    local hy = head(0, y, string.format("Quests  |  %d/%d", done, n), 14)
    local target, tq = J.TrackTarget(inst)
    local tb = button(W - 90, y - 2, "Track", 90, function() JV.Track(inst) end)
    tb.tip = target and ("Watch this dungeon's quests and point the arrow to " .. (tq and ("the start of " .. tq.n) or "the entrance"))
        or "No location data for this quest: the quests in your log are watched, no arrow"
    local jf = GD.state.jf or {}
    GD.state.jf = jf
    local allC = jf.allClasses
    if hidden > 0 or allC then
        local cb = button(W - 90 - 186, y - 2, allC and "Hide other classes' quests" or ("Show other classes (" .. hidden .. ")"), 180,
            function() jf.allClasses = not jf.allClasses or nil; s.quest, s.step = nil, nil end)
        cb.tip = "Class quests for other classes are hidden by default"
    end
    local nh = J.HiddenCount(inst) -- quests you hid (F230)
    if nh > 0 then
        local hb = button(W - 90 - 186 - 136, y - 2, jf.showHidden and "Hide hidden" or ("Show hidden (" .. nh .. ")"), 130,
            function() jf.showHidden = not jf.showHidden or nil; s.quest, s.step = nil, nil end)
        hb.tip = "Quests you hid stay out of the list and the counts"
    end
    y = hy + 4
    local PQ = ns.PartyQuests -- F227: the party grid replaces the list while "Party" is on
    if PQ and n > 0 then
        local pb = button(0, y, s.party and "Party: on" or "Party", 90, function() s.party = not s.party or nil; JV.Refresh() end)
        pb.tip = "Show who of your party is on, has done or could pick up each quest of this dungeon"
        y = y + 24
        if s.party then return JV.PartyGrid(c, y, W, inst, qs) end
    end
    if n == 0 then return text(0, y, W, "No quests for this one in the guild data" .. (hidden > 0 and " for your class." or "."), T.C.muted) end
    if not qs[tonumber(s.quest) or 0] then s.quest, s.step = 1, nil end
    local LW = math.min(250, math.floor(W * 0.45))
    local ly = y
    local okm, miss = pcall(ns.BiS and ns.BiS.Missing or function() end) -- once per list, not per row
    if not okm or type(miss) ~= "table" then miss = false end
    for i, q in ipairs(qs) do
        local status = J.QuestStatus(q.id)
        local chain = J.Chain(d, inst, q)
        local lv = q.m or q.lv
        local tag = J.ClassTag(q)
        local qh = J.QuestHelp(q)
        local off = qh.closed and "closed" or qh.notOffered and "not on Forever" or qh.hidden and "hidden" or nil
        local up = status ~= "done" and miss and J.QuestUpgrade and J.QuestUpgrade(q, miss) or nil -- F250: the missing BiS pick this quest rewards
        ly = line({ x = 0, y = ly, w = LW, h = 46, icon = Q_ICON[status], size = 13,
            text = q.n, color = off and T.C.muted or (status == "done" and T.C.green or (status == "log" and T.C.gold or T.C.white)),
            sub = (lv and ("Available from Level " .. lv) or "Level ?") .. (tag and ("  -  " .. tag) or "") .. (status == "log" and "  -  in your log" or status == "done" and "  -  done" or "")
                .. (J.QuestInside(q) and "  -  inside" or "") .. (off and ("  -  " .. off) or "") .. (chain and ("  -  " .. J.ChainText(chain)) or "") .. (up and ("  -  " .. up.text) or ""), sel = s.quest == i and not s.step,
            enter = (qh.risk or up) and function(self)
                local nm
                if up then
                    local okn, n = pcall(_G.GetItemInfo or function() end, up.id)
                    nm = okn and n or nil
                end
                tip(self, JV.QuestTipLines(q, qh, up, nm))
            end or nil,
            click = function() s.quest, s.step = i, nil; JV.Refresh() end,
            btnTex = chain and CHAIN_ICON or nil, btnTip = chain and { "Required quests", "Click to show the whole quest chain (" .. #chain.steps .. " steps)", J.ChainText(chain) } or nil,
            btnClick = chain and function() s.chains[q.id] = not s.chains[q.id] or nil; s.quest = i; JV.Refresh() end or nil }) + 3
        if chain and s.chains[q.id] then -- the numbered chain: done steps green with a check, this quest gold; a click shows that step on the right
            for k, stp in ipairs(chain.steps) do
                local col = stp.status == "done" and T.C.green or (stp.cur and T.C.gold or T.C.text)
                ly = line({ x = 16, y = ly, w = LW - 16, h = 22, size = 11, sel = s.quest == i and s.step == stp.id,
                    text = string.format("%d. %s%s", k, stp.status == "done" and "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t " or "", stp.n or "?"), color = col,
                    right = stp.lv and ("lv " .. stp.lv) or nil,
                    click = function() s.quest, s.step = i, (not stp.cur) and stp.id or nil; JV.Refresh() end,
                    enter = function(self) tip(self, { stp.n, stp.z and ("Zone: " .. stp.z) or nil, chain.name and ("Chain: " .. chain.name) or nil,
                        stp.status == "done" and "Done" or (stp.status == "log" and "In your log" or "Not done"), "Click to show this step" }) end }) + 1
            end
            ly = ly + 4
        end
    end
    -- right: the selected quest, or the selected chain step (our data for it, else what the chain knows)
    local q = qs[s.quest]
    if s.step then
        local stp
        local chain = J.Chain(d, inst, q)
        for _, x in ipairs(chain and chain.steps or {}) do if x.id == s.step then stp = x end end
        local full = J.QuestById(inst, s.step)
        q = full or (stp and { id = stp.id, n = stp.n, lv = stp.lv, z = stp.z }) or q
    end
    local cur = qs[s.quest]
    local onChain = function() s.chains[cur.id] = true end
    local ry = questDetail(LW + 12, y, W - LW - 12, q, inst, d, J.Chain(d, inst, cur) and onChain or nil)
    return JV.LeftoverRows(math.max(ly, ry) + 8, W)
end

-- F273: quest items in your bags whose quests are all handed in. One click arms a row (chat says what goes), a second click on it within 5 s
-- deletes that stack; never automatic. Under the quests, only when there is one.
function JV.LeftoverRows(y, W)
    local LQ, T = ns.LeftoverQuests, ns.Theme
    local rows = LQ and LQ.List() or {}
    if #rows == 0 then return y end
    y = head(0, y, string.format("Leftover quest items  |  %.0f", #rows), 13)
    local arm = LQ.Armed()
    for _, r in ipairs(rows) do
        local on = arm and arm.bag == r.bag and arm.slot == r.slot and arm.itemID == r.itemID
        y = line({ x = 0, y = y, w = math.min(W, 420), h = 24, size = 12, text = tostring(r.link or r.itemID) .. (r.count > 1 and string.format("  x%.0f", r.count) or ""),
            color = on and T.C.gold or T.C.text, right = on and "click again to delete" or "click to delete", sel = on and true or false,
            click = function() LQ.Click(r); JV.Refresh() end,
            enter = function(self) tip(self, { "Quest is handed in", "Click once to arm, click again within 5 s to delete this stack" }) end }) + 2
    end
    return y
end

-- ex (F159, DungeonPins.lua): { marks = quest marks by spot, states = boss states by pin index, pings = live pings, dungeon = name }
local function mapTab(c, y, W, art, pins, fl, stops, me, party, ex)
    local T = ns.Theme
    local scale = math.min(W / art.w, 300 / art.h)
    local tw, th = art.tw * scale, art.th * scale
    for i, file in ipairs(art.tiles) do
        local t = pool("tile")
        t:ClearAllPoints(); t:SetSize(tw, th)
        t:SetPoint("TOPLEFT", ((i - 1) % art.cols) * tw, -(y + math.floor((i - 1) / art.cols) * th))
        pcall(t.SetTexture, t, file); t:SetTexCoord(0, 1, 0, 1); t:SetDrawLayer("ARTWORK", 0); t:SetVertexColor(1, 1, 1)
    end
    -- boss pins (F298): x/y 0-1 of the map picture (OpenMap's boss positions), the shown floor only; with a route: its numbered stops instead
    if stops then pins = {} for _, st in ipairs(stops) do pins[#pins + 1] = { floor = fl or 1, x = st.x, y = st.y, boss = st.n .. " " .. st.text, label = st.text } end end
    if me then pins = pins or {}; pins[#pins + 1] = { floor = fl or 1, x = me.x, y = me.y, boss = "You", me = true } end
    local DP, marks, states = ns.DungeonPins, ex and ex.marks or {}, (not stops and ex and ex.states) or {}
    for i, p in ipairs(pins or {}) do
        if p.floor == (fl or 1) then
            local px, py = p.x * art.w * scale, y + p.y * art.h * scale
            if p.me then
                local t = pool("tile")
                t:ClearAllPoints(); t:SetSize(18, 18); t:SetPoint("TOPLEFT", px - 9, -(py - 9))
                pcall(t.SetTexture, t, SKULL); t:SetTexCoord(0.08, 0.92, 0.08, 0.92); t:SetDrawLayer("ARTWORK", 2); t:SetVertexColor(1, 1, 1)
            else
                local b, stt = pool("pin"), states[i]
                local m = DP and marks[DP.Key(p.floor, p.x, p.y)]
                b:ClearAllPoints(); b:SetPoint("TOPLEFT", px - 11, -(py - 11))
                pcall(b.icon.SetTexture, b.icon, SKULL); b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92); b.icon:SetDesaturated(stt == "killed")
                b:SetAlpha(stt == "killed" and 0.6 or 1); b.check:SetShown(stt == "killed"); b.edge:SetShown(stt == "next")
                b.quest:SetShown(m and true or false)
                if m then b.quest:SetDesaturated(m.state ~= "active"); b.quest:SetVertexColor(1, 1, 1, m.state == "active" and 1 or 0.7) end
                local lines = { p.label or p.boss, stt == "killed" and "Killed this lockout" or stt == "next" and "Next boss" or nil }
                for _, q in ipairs(m and m.quests or {}) do lines[#lines + 1] = (q.state == "active" and "In your log: " or "You could take: ") .. q.text end
                if ex and ex.dungeon and DP then lines[#lines + 1] = "Shift-click: ping this spot to your group" end
                b.lines = lines
                b.ping = ex and ex.dungeon and DP and function() DP.Click(ex.dungeon, p.floor, p.x, p.y, p.label or p.boss) end or nil
            end
            text(px + 13, py - 7, 160, p.boss, states[i] == "killed" and T.C.muted or T.C.gold, 11)
        end
    end
    for _, g in ipairs(ex and ex.pings or {}) do -- F159: a groupmate's ping on this floor, for DungeonPins.TTL seconds
        if g.floor == (fl or 1) then
            local px, py = g.x * art.w * scale, y + g.y * art.h * scale
            local t = pool("tile")
            t:ClearAllPoints(); t:SetSize(26, 26); t:SetPoint("TOPLEFT", px - 13, -(py - 13))
            pcall(t.SetTexture, t, ns.Positions and ns.Positions.ME or SKULL); t:SetTexCoord(0, 1, 0, 1); t:SetDrawLayer("ARTWORK", 4); t:SetVertexColor(1, 0.85, 0.2)
            text(px + 15, py + 6, 180, g.who .. ": " .. (g.label ~= "" and g.label or "here"), T.C.gold, 10)
        end
    end
    for _, p in ipairs(party or {}) do -- F160: the group on this floor (Positions.PartyDots), class-coloured dots
        local px, py = p.x * art.w * scale, y + p.y * art.h * scale
        local t = pool("tile")
        t:ClearAllPoints(); t:SetSize(14, 14); t:SetPoint("TOPLEFT", px - 7, -(py - 7))
        pcall(t.SetTexture, t, ns.Positions.DOT); t:SetTexCoord(0, 1, 0, 1); t:SetDrawLayer("ARTWORK", 3)
        local cc = _G.RAID_CLASS_COLORS and p.class and _G.RAID_CLASS_COLORS[p.class]
        if type(cc) == "table" and cc.r then t:SetVertexColor(cc.r, cc.g, cc.b) else t:SetVertexColor(0.94, 0.72, 0.22) end
        text(px + 9, py - 7, 160, p.who, T.C.text, 10)
    end
    local h = art.h * scale
    local foot = pins and #pins > 0 and "The dungeon map with the boss positions (OpenMap's data)." or "The game's own dungeon map. Boss positions are not in our data yet."
    if pins and #pins > 0 and ex and ex.dungeon then foot = foot .. " Shift-click a boss to ping it to your group. Quest mark: gold = a quest in your log needs this boss, grey = one you could take." end
    return text(0, y + h + 4, W, foot, T.C.muted)
end

-- PvP gear squares (owner 2026-12-09): icon in a quality border, short name, slot · rank/level, EP badge, a green tick when you can buy it
newSquare = function(parent) -- declared above pool()
    local T = ns.Theme
    local b = T.Panel(parent, T.C.panel, T.C.border, "Button")
    local hl = T.Fill(b, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    b.icon = T.Icon(b, 36); b.icon:SetPoint("TOPLEFT", 5, -6)
    b.name = T.Text(b, ""); b.name:SetPoint("TOPLEFT", b.icon, "TOPRIGHT", 6, 0); b.name:SetPoint("RIGHT", -6, 0); b.name:SetWordWrap(false)
    b.sub = T.Text(b, "", T.C.muted); b.sub:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -2); b.sub:SetPoint("RIGHT", -6, 0); b.sub:SetWordWrap(false)
    b.ep = T.Text(b, "", T.C.gold); b.ep:SetPoint("BOTTOMRIGHT", -6, 5); b.ep:SetJustifyH("RIGHT")
    b.cost = T.Text(b, "", T.C.muted); b.cost:SetPoint("BOTTOMLEFT", b.icon, "BOTTOMRIGHT", 6, 0); b.cost:SetPoint("RIGHT", b.ep, "LEFT", -4, 0); b.cost:SetWordWrap(false)
    b.tick = b:CreateTexture(nil, "OVERLAY"); b.tick:SetSize(16, 16); b.tick:SetPoint("TOPRIGHT", -2, -2); b.tick:SetTexture(CHECK)
    b:SetScript("OnEnter", function(self)
        local tt = _G.GameTooltip
        if not (tt and self.id) then return end
        pcall(function()
            tt:SetOwner(self, "ANCHOR_RIGHT")
            if not (tt.SetItemByID and pcall(tt.SetItemByID, tt, self.id)) then tt:SetHyperlink("item:" .. self.id) end
            if self.why then tt:AddLine(self.why, 0.6, 0.63, 0.68, true) end
            tt:Show()
        end)
    end)
    b:SetScript("OnLeave", hideTip)
    b:SetScript("OnClick", function(self)
        local sh, ct = _G.IsShiftKeyDown, _G.IsControlKeyDown
        if self.id then ns.Journal.Click(self.id, sh and sh(), ct and ct()) end
    end)
    return b
end
local function shortName(n) return (tostring(n or ""):gsub("^Premier ", "")) end
local function bindSquare(b, it, canBuy, why)
    local T, J = ns.Theme, ns.Journal
    b.id, b.why = it.id, why
    local name, q, tex = itemInfo(it.id)
    b.icon:SetItem(tex, q or it.q)
    b.name:SetText(shortName(name or it.n or ("item " .. it.id))); T.SetColor(b.name, T.QualityColor(q or it.q or 1))
    local parts = { it.slot or it.arm or it.wt or "" }
    if it.r then parts[#parts + 1] = "Rank " .. it.r elseif it.nr then parts[#parts + 1] = "Rank " .. it.nr .. " seal" elseif it.lv then parts[#parts + 1] = "Lv " .. it.lv end
    b.sub:SetText((table.concat(parts, " \194\183 "):gsub("^ \194\183 ", "")))
    local cost = J.ShopCost(it.id)
    b.cost:SetText(cost or (it.gold and J.Money(it.gold)) or "")
    local wt = ns.Wanted and ns.Wanted(it.id)
    local up = J.Upgrade(it.id)
    local g = ns.Delta and ns.Delta(it.id)
    b.ep:SetText(g and g > 0 and string.format("|cff4cc26a+%.1f EP|r", g) or (wt and string.format("%.1f EP", wt.ep)) or (up and J.UpText(up)) or "")
    b.tick:SetShown(canBuy and true or false)
end
-- one grid of squares; canBuy(it) -> bool, why(it) -> tooltip line
local function squares(y, W, items, canBuy, why)
    local Wh = ns.Where
    local cols = Wh and Wh.Cols and Wh.Cols(W, 170) or math.max(1, math.floor(W / 170))
    local cw, h = math.floor((W - (cols - 1) * 6) / cols), 56
    for i, it in ipairs(items) do
        local sq = pool("sq")
        sq:ClearAllPoints(); sq:SetSize(cw, h)
        sq:SetPoint("TOPLEFT", ((i - 1) % cols) * (cw + 6), -(y + math.floor((i - 1) / cols) * (h + 6)))
        JV.Try("pvp square", bindSquare, sq, it, canBuy(it), why(it))
    end
    return y + math.ceil(#items / cols) * (h + 6) + 4
end

local function pvpSide() local okc, f = pcall(_G.UnitFactionGroup, "player"); return okc and f == "Horde" and "H" or "A" end
-- one PvP reward row (boss-loot style): slot, level, cost (as last seen at the vendor, else the game data's gold price), can buy now
local function pvpItem(y, W, it, canBuy, why)
    local J = ns.Journal
    local cost, npc = J.ShopCost(it.id)
    local parts = { it.slot or "" }
    if it.lv then parts[#parts + 1] = "Level " .. it.lv end
    if cost then parts[#parts + 1] = cost .. (npc and npc ~= "?" and (" at " .. npc) or "")
    elseif it.gold then parts[#parts + 1] = J.Money(it.gold) end
    if canBuy then parts[#parts + 1] = "|cff4cc26acan buy now|r" elseif why then parts[#parts + 1] = "|cff9aa0ad" .. why .. "|r" end
    return lootLine(0, y, W, { id = it.id, n = it.n, s = table.concat(parts, " \194\183 "):gsub("^ \194\183 ", "") }) + 2
end
-- a collapsible group heading; -> y, open
local function pvpGroup(y, W, key, label, right, rc, defOpen)
    local s = st()
    s.pvpOpen = s.pvpOpen or {}
    local open = s.pvpOpen[key]
    if open == nil then open = defOpen and true or false end
    y = line({ x = 0, y = y, w = W, h = 22, text = (open and "- " or "+ ") .. label, color = ns.Theme.C.gold, size = 12, right = right, rightColor = rc,
        click = function() s.pvpOpen[key] = not open; JV.Refresh() end }) + 2
    return y, open
end

-- class sections (J.ByClass) as collapsible headings; inside, the rank / standing sub-headings and a grid of squares
local function pvpSections(y, W, secs, canBuy, why)
    local T = ns.Theme
    local function one(sc, x0, w)
        local yy, open = pvpGroup(y, w, "c" .. sc.key, sc.label .. " (" .. sc.n .. ")", nil, nil, sc.open)
        y = yy
        if not open then return end
        for _, sub in ipairs(sc.subs) do
            local ok = sub.met or sub.reached
            y = line({ x = x0, y = y, w = w, h = 18, text = sub.label .. " (" .. #sub.items .. ")", size = 11, color = T.C.text,
                right = (sub.met ~= nil or sub.r) and (ok and "can buy now" or "not yet") or nil, rightColor = ok and T.C.green or T.C.muted }) + 2
            y = squares(y, w, sub.items, function(it) return canBuy(it, sub) end, function(it) return why(it, sub) end)
        end
    end
    for _, sc in ipairs(secs) do
        if sc.others then
            local yy, open = pvpGroup(y, W, "others", sc.label, nil, nil, false)
            y = yy
            if open then for _, o in ipairs(sc.others) do one(o, 0, W) end end
        else one(sc, 0, W) end
    end
    return y
end

local function pvpDetail(c, y, W)
    local T, J = ns.Theme, ns.Journal
    local d = ns.GD.Data() or {}
    local side = pvpSide()
    if c.honor then
        local h = c.honor
        y = head(0, y, "Your rank: " .. h.rank, 14)
        if h.hk then y = text(0, y, W, h.hk .. " honorable kills (lifetime)") end
        if h.points and h.max and h.max > 0 then -- Forever: UnitHonor / UnitHonorMax
            y = line({ x = 0, y = y, w = math.min(W, 320), h = 30, text = "Rank points", sub = string.format("%d / %d", h.points, h.max), bar = h.points / h.max, bg = { 1, 1, 1, 0.06 } }) + 4
        end
        if h.prog then y = line({ x = 0, y = y, w = math.min(W, 320), h = 30, text = "Progress to the next rank", sub = string.format("%d%%", math.floor(h.prog * 100 + 0.5)), bar = h.prog, bg = { 1, 1, 1, 0.06 } }) + 4 end
        if h.season then y = text(0, y, W, "PvP season " .. h.season, T.C.muted) end
        local wp = c.pvpWanted
        if wp and wp.total > 0 then -- one row per reward: a plan may list two level versions of the same item (see J.DedupeVariants)
            local lvl = tonumber((call(_G.UnitLevel, "player"))) or 60
            local f = (ns.Compat and ns.Compat.ItemInfo) or (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo -- Compat.lua: C_Item first
            local list = J.DedupeVariants(wp.items, lvl, function(id) local okc, nm, _, _, _, req = pcall(f, id); if okc then return req, nm end end)
            y = head(0, y, string.format("Wanted PvP rewards  %d", #list), 12)
            for _, it in ipairs(list) do if not (hideOwned() and it.owned) then y = lootLine(0, y, W, { id = it.id }, it) + 2 end end
        end
        -- all rank gear by rank, then Forever's season gear
        local groups = J.RankGear(d, side, h.r)
        if #groups == 0 then return text(0, y + 4, W, "No PvP gear list in the guild data yet: visit a PvP quartermaster once to fill it from the game.", T.C.muted) end
        y = head(0, y + 4, "PvP gear by class", 13)
        local myR = h.r or 0
        y = pvpSections(y, W, J.ByClass(groups, J.PlayerClass()),
            function(it, sub) if sub.r then return myR >= sub.r end if it.nr then return myR >= it.nr end return sub.key == "season" end,
            function(it, sub) return sub.r and ("Needs rank " .. sub.r .. " (" .. (J.RANKS[side][sub.r] or "?") .. ")") or (it.nr and ("Upgrade with an Emboldened Seal: rank " .. it.nr)) or nil end)
        local ls = ns.Rep and ns.Rep.LearnedSummary and select(2, pcall(ns.Rep.LearnedSummary))
        if type(ls) == "table" and ls.vendors > 0 then y = text(0, y + 4, W, string.format("Learned from the game: %d vendors, %d gear items, %d trainers.", ls.vendors, ls.items, ls.trainers), T.C.muted, 11) end
        return text(0, y + 4, W, "Lists: Forever's game data (wago.tools) and AtlasLoot. Costs show once you have opened the quartermaster.", T.C.muted, 11)
    end
    local b = c.bg
    y = text(0, y, W, "Level bracket: " .. (b.lv or "see the battlemaster") .. (b.size and ("    Teams: " .. b.size) or ""))
    local cal = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.calendar
    local e = J.CallToArms(cal, b.n, now())
    if e then y = text(0, y, W, string.format("%s - %s until %s", e.title, J.CtaText(e), (_G.date or os.date)("%a %d %b %H:%M", e["end"])), T.C.gold)
    else y = text(0, y, W, "No Call to Arms for this battleground right now" .. (cal and "" or " (the game calendar has not been read yet)"), T.C.muted) end
    local h = J.Honor()
    if h then y = text(0, y, W, "Your rank: " .. h.rank .. (h.hk and ("  -  " .. h.hk .. " honorable kills") or "")) end
    -- Reputation rewards: your standing with a bar, then the quartermaster's items by the standing they need
    local fac = b.rep and b.rep[side == "H" and 2 or 1]
    local rr = J.RepRewards(d, b.n, side, nil)
    fac = rr and rr.faction or fac
    if not fac then return y end
    local rep = J.Rep(fac)
    rr = J.RepRewards(d, b.n, side, rep)
    y = head(0, y + 6, "Reputation rewards - " .. fac, 13)
    y = line({ x = 0, y = y, w = math.min(W, 360), h = 32, text = fac, sub = rep and (rep.label .. (rep.max > 0 and string.format("  %d/%d", rep.cur, rep.max) or "")) or "No standing yet (not met)",
        bar = rep and rep.max > 0 and rep.cur / rep.max or 0, bg = { 1, 1, 1, 0.06 } }) + 4
    if not rr or #rr.groups == 0 then return text(0, y, W, "Visit the " .. fac .. " quartermaster once to fill this list.", T.C.muted) end
    local seen = false
    for _, g in ipairs(rr.groups) do for _, it in ipairs(g.items) do if J.ShopCost(it.id) then seen = true end end end
    y = pvpSections(y, W, J.ByClass(rr.groups, J.PlayerClass()), function(_, sub) return sub.met end, function(_, sub) return not sub.met and ("Needs " .. sub.label) or nil end)
    if not seen then y = text(0, y + 4, W, "Visit the " .. fac .. " quartermaster once to fill in the costs.", T.C.muted, 11) end
    return y
end

-- the checklist as status chips (level, attunement x/y with a bar, quests to get, waypoint); the attunement chip opens its chain inline
local CHIP_C = { red = { 0.75, 0.15, 0.12, 0.35 }, green = { 0.2, 0.6, 0.25, 0.3 }, grey = { 1, 1, 1, 0.06 }, gold = { 0.85, 0.65, 0.15, 0.25 } }
local function checklist(c, y, W)
    local T, J = ns.Theme, ns.Journal
    local s = st()
    local rows = J.Prep(c.inst, tonumber((call(_G.UnitLevel, "player"))) or 1)
    local att, pr
    local x, ch = 0, 34
    for _, r in ipairs(rows) do
        if r.k == "sec" then y = head(0, y, r.name, 11)
        else
            local label, val, bg, w, click = r.name, r.val or r.sub, CHIP_C.grey, 150, r.fn
            if r.chip == "level" then label, bg = "Level " .. tostring(c.inst.lv), r.band == "low" and CHIP_C.red or (r.band == "ok" and CHIP_C.green or CHIP_C.grey)
            elseif r.chip == "attune" then
                att = r; w = 240; bg = r.done and CHIP_C.green or CHIP_C.gold
                label, val = r.name .. "  " .. r.val, r.done and "attuned" or (s.attune and "hide steps" or "show steps")
                click = function() s.attune = not s.attune or nil end
            elseif r.chip == "quests" then -- F410: the pre-run checklist opens under the chips
                pr = r; label, bg, w = "Pre-run quests", r.done and CHIP_C.green or CHIP_C.gold, 190
                val = r.done and r.val or (r.val .. (s.prerun and "  -  hide" or "  -  show"))
                click = not r.done and function() s.prerun = not s.prerun or nil end or nil
            elseif r.chip == "inside" then label, bg, w = "Quests inside  " .. r.val, r.done and CHIP_C.green or CHIP_C.gold, 220 -- F062: done marks, a click goes to the door
            elseif r.chip == "way" then label, val, bg = "Waypoint", "to the entrance", CHIP_C.grey end
            if x > 0 and x + w > W then x = 0; y = y + ch + 4 end
            line({ x = x, y = y, w = w, h = ch, text = label, sub = val, size = 11, bg = bg, bar = r.chip == "attune" and r.frac or nil,
                color = r.band == "low" and T.C.red or T.C.white,
                click = click and function() click(); JV.Refresh() end or nil, enter = r.tip and function(self) tip(self, r.tip) end or nil })
            x = x + w + 4
        end
    end
    local bg, bn = nil, nil -- F245: what this dungeon's drops add to your BiS picks (summed gain)
    if ns.BiS and ns.BiS.GainAt then bg, bn = ns.BiS.GainAt(c.inst.n or c.name) end
    if bg then
        if x > 0 and x + 190 > W then x = 0; y = y + ch + 4 end
        line({ x = x, y = y, w = 190, h = ch, text = "BiS picks drop here", sub = string.format("%d lacking, +%.0f gain", bn, bg), size = 11, bg = CHIP_C.gold, color = T.C.white })
        x = x + 194
    end
    if x > 0 then y = y + ch + 4 end
    if att and s.attune then y = JV.AttuneSteps(att.attune, y, W) end
    if pr and s.prerun and not pr.done then y = JV.PrerunSteps(pr.prerun, y, W) end
    return y
end
-- F410: the pre-run checklist inline: numbered steps (prerequisites first, gold = take it now, grey = later or locked), giver and spot,
-- why a step is there; "Waypoints to the givers" queues every giver on the map pin (Way.Set), the quests left out say why
function JV.PrerunSteps(p, y, W)
    local T = ns.Theme
    for k, x in ipairs(p.steps) do
        local g = x.giver
        local where = g and (tostring(g[1]) .. (g[2] and (", " .. g[2]) or "") .. (tonumber(g[3]) and string.format(" %.0f, %.0f", g[3], g[4]) or "")) or "giver not in the data"
        y = line({ x = 0, y = y, w = W, h = 20, size = 11, text = string.format("%d. %s", k, x.n), color = (x.state == "available" or x.state == "todo") and T.C.gold or T.C.text,
            right = where .. (x.why and ("  -  " .. x.why) or ""), rightColor = T.C.muted,
            click = x.pt and function() if ns.Way and ns.Way.Set then pcall(ns.Way.Set, { x.pt }) end end or nil }) + 1
    end
    for _, d in ipairs(p.dropped) do y = text(0, y, W, "Left out: " .. d.n .. " (" .. d.why .. ")", T.C.muted, 11) end
    local route = p.route or ns.Journal.PickupRoute(p.inst, p.level, nil, nil, p)
    if #route.stops > 0 then -- F062: nearest giver first from where you stand, one stop per giver
        local names = {}
        for i, st in ipairs(route.stops) do names[#names + 1] = i .. ". " .. st.giver .. (st.zone and (" (" .. st.zone .. ")") or "") end
        y = text(0, y + 2, W, "Pick-up route: " .. table.concat(names, "  ->  "), T.C.gold, 11)
        local rb = button(0, y + 2, "Pick-up route", 180, function() if ns.Way and ns.Way.Set then pcall(ns.Way.Set, route.points) end end)
        rb.tip = "Walk the givers nearest first (the first is pinned; the next when you get there)"
        y = y + 26
    end
    if #p.points > 0 then
        local b = button(0, y + 2, "Waypoints to the givers", 180, function() if ns.Way and ns.Way.Set then pcall(ns.Way.Set, p.points) end end)
        b.tip = "Pin the first giver on the map; the next one is pinned when you get there"
        y = y + 24
    end
    return text(0, y, W, "Prerequisites: QuestieDB (GPL-3.0) in TorporSim_Guild; not checked in game.", T.C.muted, 10) + 6
end
-- the attunement chain inline: numbered steps (done green, next gold), a click shows the step; Show on Map / Track for the selected one
function JV.AttuneSteps(a, y, W)
    local T = ns.Theme
    local s = st()
    local LW = math.min(250, math.floor(W * 0.45))
    local sel
    for _, x in ipairs(a.steps) do if x.id == s.astep then sel = x end end
    if not sel then for _, x in ipairs(a.steps) do if x.next then sel = x end end end
    sel = sel or a.steps[1]
    local ly = y
    for k, x in ipairs(a.steps) do
        ly = line({ x = 0, y = ly, w = LW, h = 22, size = 11, sel = sel == x,
            text = string.format("%d. %s%s", k, x.status == "done" and "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t " or "", x.n),
            color = x.status == "done" and T.C.green or (x.next and T.C.gold or T.C.text), right = x.next and "next" or nil, rightColor = T.C.gold,
            click = function() s.astep = x.id; JV.Refresh() end }) + 1
    end
    if a.how and #a.steps == 0 then ly = text(0, ly, LW, a.how, T.C.muted) end
    local rx, rw, ry = LW + 12, W - LW - 12, y
    if sel then
        ry = head(rx, ry, sel.n, 14)
        ry = text(rx, ry, rw, sel.status == "done" and "Done" or (sel.status == "log" and "In your log" or (sel.next and "Your next step" or "Not done yet")), sel.next and T.C.gold or T.C.muted, 12)
        if sel.text then ry = head(rx, ry + 2, "What to do", 12); ry = text(rx, ry, rw, sel.text, nil, 12) end
        if sel.pt then
            local b = button(rx, ry, "Show on Map", 110, function() JV.ShowOnMap(sel.pt) end); b.tip = "Open the world map with a pin and the arrow on it"
            local t = button(rx + 116, ry, "Track arrow", 100, function() if ns.Way and ns.Way.Set then pcall(ns.Way.Set, { sel.pt }) end end); t.tip = "Point the arrow at this step"
            ry = ry + 24
        else ry = text(rx, ry, rw, "No location data for this step.", T.C.muted, 11) end
    end
    return math.max(ly, ry) + 8
end

---------------------------------------------------------------- refresh
local function cardsFor(kind, noQ)
    local GD, J = ns.GD, ns.Journal
    local d = GD.Data()
    if not d or kind == "history" or kind == "attune" or kind == "sets" then return {} end
    local s, jf = st(), GD.state.jf or {}
    local m = wantedModel()
    local f = { q = not noQ and jf.q or nil, wantedOnly = s.wanted, model = m, delta = ns.Delta, raidsExtra = d.ri, raidFacts = d.raids }
    if kind == "pvp" then
        f.bgs = J.Battlegrounds()
        f.honor = J.Honor()
        if m then -- wanted PvP rewards: the plan's off-instance items of kind "pvp"
            local wp = { have = 0, total = 0, items = {} }
            for _, g in ipairs({ m.world, unpack(m.groups or {}) }) do
                for _, it in ipairs(g and g.items or {}) do if it.kind == "pvp" then wp.items[#wp.items + 1] = it; wp.total = wp.total + 1; if it.owned then wp.have = wp.have + 1 end end end
            end
            f.pvpWanted = wp
            f.honor = f.honor or (wp.total > 0 and { rank = "none yet (Civilian)", no = 0, r = 0 }) or nil
        end
        local cal = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.calendar
        local cards = J.Cards({}, "pvp", f)
        local fmt = function(t) return (_G.date or os.date)("%a %d %b %H:%M", t) end
        for _, c in ipairs(cards) do
            if c.bg then -- Call to Arms badge (the game calendar): the bonus as the event states it, else the next one
                local t, e = now(), J.CallToArms(cal, c.name, now())
                local nx = J.CallToArmsNext(cal, c.name, t)
                if e then
                    c.cta, c.ctaSub = J.CtaText(e), "until " .. fmt(e["end"])
                    c.tip = { c.name, c.cta, "From " .. fmt(e.start) .. " until " .. fmt(e["end"]), e.desc, nx and ("Next: " .. fmt(nx.start)) or nil }
                elseif nx then
                    c.ctaNext = "CtA from " .. (_G.date or os.date)("%a %d %b", nx.start)
                    c.tip = { c.name, "Next Call to Arms: " .. fmt(nx.start) .. " until " .. fmt(nx["end"] or nx.start), c.size and ("Teams: " .. c.size) or nil, c.lv ~= "" and ("Levels " .. c.lv) or nil }
                end
            end
        end
        return cards
    end
    local cards = J.Cards(GD.Instances(d, GD.Faction()), kind, f)
    if kind == "raid" then
        for _, c in ipairs(cards) do if c.name then c.players = J.RaidSize(c.name); c.extra = JV.ResetShort(c.name) end end
    end
    for _, c in ipairs(cards) do if c.name and not c.head then JV.Try("looking " .. tostring(c.name), JV.AddLooking, c) end end
    return cards
end

---------------------------------------------------------------- list pages (owner 2026-12-09: OneForAll's layout as a pattern only, no code/art/text
-- of it): a left sub-nav (Dungeons, Raids, History, Attunements, PvP + context links), sortable tables grouped by level bracket / raid
-- size, History of your runs and the Attunements tree. Drawn into the grid's scroll child with the pooled lines (pool keys "_g").
local NAVW = 150
local TERR = { Alliance = "Interface\\TargetingFrame\\UI-PVP-Alliance", Horde = "Interface\\TargetingFrame\\UI-PVP-Horde", contested = "Interface\\TargetingFrame\\UI-PVP-FFA" }
local NOTREADY, MAPICON, ALERT = "Interface\\RaidFrame\\ReadyCheck-NotReady", "Interface\\Icons\\INV_Misc_Map_01", "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew"
local DEL = "Interface\\Buttons\\UI-StopButton"
local SIZE_C = { [10] = { 0.12, 1, 0 }, [20] = { 0.25, 0.6, 1 }, [40] = { 0.69, 0.35, 0.95 } }
local MODES = { { "dungeon", "Dungeons", "Interface\\Icons\\INV_Misc_Key_14" }, { "raid", "Raids", "Interface\\Icons\\INV_Misc_Head_Dragon_Black" },
    { "history", "History", "Interface\\Icons\\INV_Misc_PocketWatch_01" }, { "attune", "Attunements", "Interface\\Icons\\INV_Jewelry_Talisman_11" },
    { "pvp", "PvP", "Interface\\Icons\\INV_BannerPVP_02" }, { "sets", "Item sets", "Interface\\Icons\\INV_Chest_Plate02" } }
local function ic(path, size) return "|T" .. path .. ":" .. (size or 14) .. "|t" end
local function onGrid(fn, ...) -- the pooled widgets on the grid's scroll child
    local pb, pk = V.body, V.pk
    V.body, V.pk = V.gchild, "_g"
    local ok, a = pcall(fn, ...)
    V.body, V.pk = pb, pk
    if not ok then error(a, 0) end
    return a
end
local function mmss(s) s = math.floor(tonumber(s) or 0); return s >= 3600 and string.format("%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) or string.format("%d:%02d", s / 60, s % 60) end
local function go(kind) local s = st(); s.kind, s.open = kind, nil; JV.Refresh(true) end

-- a narrow sub-nav button as wide as its label (owner 2026-12-11: a fixed 84 px cut "Attunements" to "Attuneme...")
function JV.NavButtonW(label) return math.max(60, math.ceil(#tostring(label or "") * 7) + 16) end
-- the sub-nav: modes, then the page's context links { {label, right, click, sel} }; narrow panes get a row of buttons on top instead
local function nav(W, ctx)
    local T, s = ns.Theme, st()
    if W < 560 then
        local x = 0
        for _, m in ipairs(MODES) do
            local bw = JV.NavButtonW(m[2])
            if x > 0 and x + bw > W then break end
            local b = button(x, 0, m[2], bw, function() go(m[1]) end)
            if b.SetBackdropBorderColor then local col = s.kind == m[1] and T.C.gold or T.C.border; b:SetBackdropBorderColor(col[1], col[2], col[3], 1) end
            x = x + bw + 3
        end
        return 0, 26, W, 26
    end
    local y = 0
    for _, m in ipairs(MODES) do
        y = line({ x = 0, y = y, w = NAVW, h = 24, icon = m[3], size = 12, text = m[2], sel = s.kind == m[1], color = s.kind == m[1] and T.C.gold or T.C.text,
            click = function() go(m[1]) end }) + 2
        if s.kind == m[1] then
            for _, c in ipairs(ctx or {}) do
                y = line({ x = 12, y = y, w = NAVW - 12, h = 18, size = 10, text = c[1], right = c[2], sel = c[4], color = c[4] and T.C.gold or T.C.muted, click = c[3] }) + 1
            end
            y = y + 4
        end
    end
    local ln = pool("tile")
    pcall(ln.SetColorTexture, ln, 1, 1, 1, 0.08); ln:ClearAllPoints(); ln:SetPoint("TOPLEFT", NAVW + 5, 0); ln:SetSize(1, math.max(y, 400))
    return NAVW + 12, 0, W - NAVW - 12, y
end

local function pageHead(x, y, w, icon, title, sub, right)
    return line({ x = x, y = y, w = w, h = 40, icon = icon, size = 15, text = title, color = ns.Theme.C.gold, sub = sub, right = right }) + 6
end

---------------------------------------------------------------- Dungeons / Raids tables
-- ep: the Drop list's numbers by name (DropTable.ByName) adds Wanted, EP, EP left and + Plan. Narrow: the Zone column shrinks first,
-- then goes; then Quests, Key and Size (all in the detail) so the name keeps NAME_MIN
local NAME_MIN = 150
local function tableCols(kind, w, ep)
    local n = ep and w < 520 -- narrow with the EP columns: tighter widths
    local c = { { "name", kind == "raid" and "Raid" or "Dungeon" }, { "level", "Level", n and 44 or 56 } }
    local epW = ep and 214 or 0
    if kind == "raid" then c[#c + 1] = { "size", "Size", 50 } elseif w >= 620 + epW then c[#c + 1] = { "terr", "", 30 } end
    local zi = #c + 1
    c[#c + 1] = kind == "raid" and { "key", "Attunement", 76 } or { "key", "Key", 40 }
    c[#c + 1] = kind == "raid" and { "reset", "Reset", 96 } or { "quests", "Quests", 60 } -- raids have no quests here: the reset countdown (4.20)
    if ep then
        c[#c + 1] = { "wanted", "Wanted", n and 46 or 52 }; c[#c + 1] = { "best", "EP", n and 40 or 46 }
        c[#c + 1] = { "need", "EP left", n and 48 or 56 }; c[#c + 1] = { "plan", "", n and 54 or 60 }
    end
    c[#c + 1] = { "act", "", 30 }
    local function used() local u = 0; for i = 2, #c do u = u + c[i][3] end; return u end
    local zw = math.min(150, math.floor(w * 0.2), w - used() - NAME_MIN)
    if w >= 540 and zw >= 60 then table.insert(c, zi, { "zone", "Zone", zw }) end
    for _, k in ipairs({ "quests", "reset", "key", "size" }) do
        if w - used() >= NAME_MIN then break end
        for i, x in ipairs(c) do if x[1] == k then table.remove(c, i); break end end
    end
    c[1][3] = w - used()
    return c
end
JV.TableCols = tableCols -- tests: the columns fit every width

local function keyCell(v)
    if v == true then return ic(CHECK) elseif v == false then return ic(NOTREADY) elseif v == "?" then return "?" end
    return ""
end

local function listTable(x0, y, W, kind)
    local T, J, s = ns.Theme, ns.Journal, st()
    local jf = ns.GD.state.jf or {}
    s.coll = s.coll or {}
    local DT = ns.DropTable
    local m = DT and DT.ByName and wantedModel()
    local ep = m and DT.ByName(m, DT.Env and DT.Env()) or nil -- the Drop list's own rows: same Wanted / EP / EP left
    local groups = J.ListRows(cardsFor(kind, true), kind, { sort = s.sort, desc = s.desc, q = jf.q, ep = ep })
    local raid = kind == "raid"
    y = pageHead(x0, y, W, raid and MODES[2][3] or MODES[1][3], raid and "Raids" or "Dungeons",
        raid and "Forever's raids: size, attunement and when they open. Click one to open it." or "Bosses, loot, quests and keys of every dungeon. Click one to open it.")
    local cols = tableCols(kind, W, ep)
    local x = x0
    for _, c in ipairs(cols) do -- header: click a column to sort by it (again: reverse)
        if c[2] ~= "" then
            local sel = (s.sort or "level") == c[1]
            local b = button(x, y, c[2] .. (sel and (s.desc and " v" or " ^") or ""), math.max(30, c[3] - 4),
                function() if (s.sort or "level") == c[1] then s.desc = not s.desc or nil else s.sort, s.desc = c[1], nil end end)
            b.tip = "Sort by " .. c[2]
        end
        x = x + c[3]
    end
    y = y + 24
    local closed = raid and select(2, JV.RaidOpen())
    local rowH = 34
    local marks = {}
    for _, g in ipairs(groups) do
        marks[#marks + 1] = { g.label, g.n, y }
        local open = not s.coll[g.label]
        y = line({ x = x0, y = y, w = W, h = 22, size = 12, text = (open and "-  " or "+  ") .. g.label, color = T.C.gold, bg = { 1, 1, 1, 0.07 },
            right = g.n .. (raid and (g.n == 1 and " raid" or " raids") or (g.n == 1 and " dungeon" or " dungeons")), click = function() s.coll[g.label] = open or nil; JV.Refresh() end }) + 2
        if open then
            for _, r in ipairs(g.rows) do
                local e = J.Entrance(r.inst)
                local tipL = e and string.format("%s entrance, %s (%.1f, %.1f)", raid and "Raid" or "Dungeon", e.zone or r.zone or "?", e.x, e.y) or nil
                line({ x = x0, y = y, w = W, h = rowH, click = function() s.open, s.tab, s.boss, s.quest, s.chains = r.card.key, nil, nil, nil, {}; JV.Refresh(true) end,
                    enter = function(self) tip(self, { r.name, r.inst.loc, raid and JV.RaidClock(r.name) or nil }) end,
                    btnTex = e and MAPICON or nil, btnTip = tipL and { tipL, "Click: pin and arrow on the world map" } or nil, btnClick = e and function() JV.ShowOnMap(e) end or nil })
                local cx = x0
                for _, c in ipairs(cols) do
                    local k, w = c[1], c[3]
                    if k == "name" then
                        local tile, bw = pool("tile"), w >= 200 and 72 or 44 -- a narrow table: a smaller banner, more name
                        local okA, art, _, asp = pcall(J.Art, r.name)
                        tile:ClearAllPoints(); tile:SetSize(bw, rowH - 6); tile:SetPoint("TOPLEFT", cx + 3, -(y + 3))
                        if okA and art and pcall(tile.SetTexture, tile, art) then tile:SetTexCoord(J.Crop(asp or 4 / 3, bw / (rowH - 6)))
                        else pcall(tile.SetColorTexture, tile, 0.16, 0.12, 0.07, 1); tile:SetTexCoord(0, 1, 0, 1) end
                        local nm = (raid and closed and (ic(ALERT) .. " ") or "") .. r.name .. (r.new and "  |cff40ff40NEW|r" or "")
                        text(cx + bw + 8, y + 10, w - bw - 12, nm, T.C.gold, 12)
                    elseif k == "level" then text(cx, y + 11, w, r.lv ~= "" and r.lv or "-", T.C.text, 11)
                    elseif k == "size" then local c3 = SIZE_C[r.size] or T.C.text; text(cx, y + 11, w, r.size .. "", { c3[1], c3[2], c3[3] }, 12)
                    elseif k == "terr" then text(cx, y + 9, w, ic(TERR[r.terr] or TERR.contested, 18), nil, 11)
                    elseif k == "zone" then text(cx, y + 11, w - 4, r.zone or "-", T.C.muted, 11)
                    elseif k == "key" and raid and r.att == nil then -- no attunement chain in Attune.lua: the raid facts' (or 'not known yet')
                        local f
                        for _, x in ipairs(J.RaidFacts(r.name, ns.GD.Data() and ns.GD.Data().raids)) do if x.label == "Attunement" then f = x end end
                        text(cx, y + 11, w - 2, f and (f.missing and "not known yet" or T.Unconfirmed(f.text, f.v)) or "", f and f.missing and T.C.muted or T.C.text, 10)
                    elseif k == "reset" then text(cx, y + 11, w - 2, JV.ResetShort(r.name), T.C.text, 11)
                    elseif k == "key" then text(cx + 8, y + 10, w, keyCell(raid and r.att or r.key), nil, 12)
                    elseif k == "quests" then text(cx, y + 11, w, r.qtext, r.total > 0 and r.done == r.total and T.C.green or T.C.text, 11)
                    elseif k == "wanted" then
                        local e = r.ep
                        text(cx, y + 11, w, e and (e.have .. " / " .. e.total) or "-", e and (e.have == e.total and T.C.green or T.C.gold) or T.C.muted, 11)
                    elseif k == "best" or k == "need" then
                        local v = r.ep and r.ep[k] or 0
                        text(cx, y + 11, w, v > 0 and string.format("+%.1f", v) or "-", v > 0 and T.C.green or T.C.muted, 11)
                    elseif k == "plan" and r.ep then
                        local inP = DT.InPlan(r.ep.key)
                        local b = button(cx, y + 8, inP and "In plan" or "+ Plan", w - 6, function() DT.SetPlan(r.ep, not inP, DT.Route) end)
                        b.tip = inP and "In your plan: click to take it out" or "Add to plan: its quests, the way to the entrance and the turn-ins"
                    end
                    cx = cx + w
                end
                y = y + rowH + 2
            end
        end
    end
    if #groups == 0 then y = text(x0, y + 10, W, "Nothing matches", T.C.muted, 12) end
    return y, marks
end

---------------------------------------------------------------- History
local function lootValue(list)
    local v = 0
    for _, l in ipairs(list or {}) do
        local CP = ns.Compat
        local okc, p = pcall(function() return select(11, (CP and CP.ItemInfo or _G.GetItemInfo)(l.id)) end)
        v = v + (okc and tonumber(p) or 0)
    end
    return v
end
local function statCard(x, y, w, value, label, sub)
    return line({ x = x, y = y, w = w, h = 46, size = 14, text = value, color = ns.Theme.C.gold, sub = label .. (sub and ("   " .. sub) or ""), bg = { 1, 1, 1, 0.06 } })
end
-- F225: share this run as a string, paste one to compare against, the comparison and the imported runs (RunShare.lua; in the existing History pane)
local function runShareBlock(rx, ry, rw, r)
    local RS, T = ns.RunShare, ns.Theme
    if not RS then return ry end
    ry = head(rx, ry + 4, "Share and compare", 13)
    if not RS.Enabled() then
        return text(rx, ry, rw, "Run sharing is off. Turn on \"share finished runs\" in the TorporSim settings (Dungeon timer).", T.C.muted, 11)
    end
    local UI = ns.UI
    button(rx, ry, "Copy share string", 120, function()
        local str, why = RS.Encode(r)
        if str and UI and UI.Show then UI.Show(str, "Share this run (copy it, nothing is sent)") else print(why or "") end
    end)
    button(rx + 126, ry, "Paste to compare", 110, function() if UI and UI.ShowImport then UI.ShowImport() end end)
    ry = ry + 24
    local rows = RS.Rows(r)
    if rows then
        ry = text(rx, ry, rw, rows.head, T.C.gold, 11)
        for _, b in ipairs(rows.bosses) do
            ry = line({ x = rx, y = ry, w = rw, h = 22, text = b.boss, right = b.text, rightColor = b.delta <= 0 and T.C.green or T.C.muted }) + 1
        end
    end
    for _, x in ipairs(RS.Imports()) do
        if x.inst == r.inst then
            local min = math.floor((x.dur or 0) / 60)
            ry = line({ x = rx, y = ry, w = rw, h = 22, text = x.from, sub = string.format("%.0f min, %.0f deaths%s", min, x.deaths or 0, x.partial and ", partial" or ""),
                btnTex = DEL, btnTip = { "Delete this imported run" },
                btnClick = function() RS.Delete(x.inst, x.start, x.from); JV.Refresh() end }) + 1
        end
    end
    return ry
end

local function history(x0, y, W)
    local T, J, H, s = ns.Theme, ns.Journal, ns.History, st()
    local fmt = function(t) return (_G.date or os.date)("%a %d %b %H:%M", t or 0) end
    y = pageHead(x0, y, W, MODES[3][3], "History", "Your dungeon and raid runs, newest first. Click one for its time, kills and loot.")
    local list = H and H.Runs() or {}
    if #list == 0 then return text(x0, y, W, "No runs yet. A run is recorded when you kill a boss in a dungeon or raid.", T.C.muted, 12) end
    local wide = W >= 600
    local LW = wide and math.min(260, math.floor(W * 0.4)) or W
    local sel
    for _, e in ipairs(list) do if e.r.id == s.hrun then sel = e end end
    sel = sel or list[1]
    local ly = y
    for _, e in ipairs(list) do
        local r = e.r
        local done = r.total and (r.bosses or 0) >= r.total
        ly = line({ x = x0, y = ly, w = LW, h = 34, size = 11, sel = e == sel, text = r.title or "?", color = T.C.gold, sub = fmt(r.when) .. "   " .. mmss(r.dur),
            right = done and "Completed" or ((r.bosses or 0) .. " bosses"), rightColor = done and T.C.green or T.C.muted,
            click = function() s.hrun = r.id; JV.Refresh() end, btnTex = DEL, btnTip = { "Delete this run" },
            btnClick = function() H.Delete(r.id); if s.hrun == r.id then s.hrun = nil end; JV.Refresh() end }) + 2
    end
    local rx, rw, ry = wide and (x0 + LW + 12) or x0, wide and (W - LW - 12) or W, wide and y or (ly + 10)
    local r, h = sel.r, sel.h or {}
    local raid = J.ForeverRaid(r.title or "") and true or false
    local done = r.total and (r.bosses or 0) >= r.total
    ry = line({ x = rx, y = ry, w = rw, h = 40, size = 15, text = (r.title or "?") .. "  " .. (raid and "|cffff8040Raid|r" or "|cff40c0ffParty|r"), color = T.C.gold,
        sub = fmt(r.when), right = done and "Completed" or "Not completed", rightColor = done and T.C.green or T.C.muted }) + 6
    local agg = H.Aggregate(list, r.inst)
    local cw = math.floor((rw - 12) / 3)
    local lv = lootValue(h.loot)
    local cards = { { mmss(r.dur), "Time", agg.best and ("Best " .. mmss(agg.best)) },
        { tostring(r.deaths or 0), "Deaths" }, { h.mobs and tostring(h.mobs) or "-", "Mobs killed" },
        { h.xp and tostring(h.xp) or "-", "XP from mobs" }, { h.gold and J.Money(h.gold) or "-", "Gold earned", lv > 0 and ("+ " .. J.Money(lv) .. " loot") or nil },
        { tostring(agg.n), "Runs of this dungeon", agg.avg and ("avg " .. mmss(agg.avg)) } }
    if rw < 360 then cw = rw end
    local per = rw < 360 and 1 or 3
    for i, c in ipairs(cards) do
        local col, row = (i - 1) % per, math.floor((i - 1) / per)
        statCard(rx + col * (cw + 6), ry + row * 50, cw, c[1], c[2], c[3])
    end
    ry = ry + math.ceil(#cards / per) * 50 + 6
    if type(r.splits) == "table" and #r.splits > 0 then
        ry = head(rx, ry, "Bosses", 13)
        for _, sp in ipairs(r.splits) do
            ry = line({ x = rx, y = ry, w = rw, h = 26, portrait = J.BossDisplay(sp.boss), icon = J.BossDisplay(sp.boss) and nil or SKULL, text = sp.boss, right = mmss(sp.t) .. " into the run" }) + 1
        end
    end
    if #(h.loot or {}) > 0 then
        ry = head(rx, ry + 4, "Loot", 13)
        for _, l in ipairs(h.loot) do
            local name, q, tex = itemInfo(l.id)
            ry = line({ x = rx, y = ry, w = rw, h = 24, icon = tex, quality = q, text = name or l.link or ("item " .. l.id), right = l.who,
                enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. l.id); tt:Show() end) end end }) + 1
        end
    end
    local led = H.Ledger and H.Ledger(h) or {}
    if #led > 0 then -- F047: the run's loot & disenchant ledger (History.lua), 40 at most; it replaces the chat-parsed rolls below
        ry = head(rx, ry + 4, "Loot ledger", 13)
        local sm = H.LedgerSummary and H.LedgerSummary(h)
        if sm then ry = text(rx, ry, rw, sm.text, T.C.gold, 11) end
        for _, l in ipairs(led) do
            local name, q, tex = itemInfo(l.id)
            local how = l.allPassed and "All passed" or ((l.how == "de" and "Disenchant" or "Roll") .. (l.roll and (" " .. l.roll) or ""))
            ry = line({ x = rx, y = ry, w = rw, h = 34, size = 11, icon = tex, quality = q, text = name or ("item " .. l.id), sub = l.boss ~= "?" and l.boss or nil,
                right = how .. (l.winner and ("  " .. l.winner) or ""),
                enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. l.id); tt:Show() end) end end }) + 1
        end
    elseif #(h.rolls or {}) > 0 then
        ry = head(rx, ry + 4, "Loot rolls", 13)
        local RI = { need = "Interface\\Buttons\\UI-GroupLoot-Dice-Up", greed = "Interface\\Buttons\\UI-GroupLoot-Coin-Up" }
        for _, l in ipairs(h.rolls) do
            local name, q, tex = itemInfo(l.id)
            ry = line({ x = rx, y = ry, w = rw, h = 24, icon = tex, quality = q, text = name or ("item " .. l.id),
                right = (RI[l.kind or ""] and ic(RI[l.kind]) .. " " or "") .. (l.roll and (l.roll .. "  ") or "") .. (l.who or "?") }) + 1
        end
    end
    ry = runShareBlock(rx, ry, rw, r)
    if ns.FightReplay then ry = ns.FightReplay.Draw(V.gchild, rx, ry + 4, rw, r, function() JV.Refresh() end) end -- boss fight replays (FightReplay.lua), with or without rolls
    local RS = ns.Rolls
    local sum = RS and RS.Summary(h)
    if sum then -- your own rolls with John's word on each (Rolls.lua)
        ry = head(rx, ry + 4, "Your rolls", 13)
        ry = text(rx, ry, rw, sum.text, T.C.gold, 11)
        for _, m in ipairs(h.mine) do
            local name, q, tex = itemInfo(m.id)
            local c = RS.COLOR[m.john] or RS.COLOR.pass
            ry = line({ x = rx, y = ry, w = rw, h = 24, icon = tex, quality = q, text = name or m.link or ("item " .. tostring(m.id)),
                right = string.format("|cff%02x%02x%02xJohn: %s|r  you: %s%s", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), RS.WORD[m.john] or "?", RS.WORD[m.pick] or "?", m.auto and " (auto)" or ""),
                enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. m.id); tt:AddLine(RS.Tip({ verdict = m.john, reason = m.why }), 1, 1, 1, true); tt:Show() end) end end }) + 1
        end
    end
    if not sel.h then ry = text(rx, ry + 4, rw, "Mobs, XP, gold, loot and rolls are recorded for runs from this version on.", T.C.muted, 11) end
    return math.max(ly, ry)
end

---------------------------------------------------------------- Attunements
local STATE_C = { done = { 0.2, 0.6, 0.25, 0.35 }, log = { 0.2, 0.45, 0.9, 0.35 }, next = { 0.85, 0.65, 0.15, 0.35 }, todo = { 1, 1, 1, 0.06 } }
local function guildStep(d, id) -- guild data chain step by quest id: { n, t (what to do), z (zone) }
    for _, ch in pairs(type(d) == "table" and type(d.chains) == "table" and d.chains or {}) do
        for _, x in ipairs(ch.s or {}) do if x.q == id then return x end end
    end
end
local function attunements(x0, y, W)
    local T, J, s = ns.Theme, ns.Journal, st()
    local d = ns.GD.Data()
    local list = J.AttuneList()
    if #list == 0 then return pageHead(x0, y, W, MODES[4][3], "Attunements", "The client cannot tell your attunement quests yet.") end
    local a
    for _, c in ipairs(list) do if c.id == s.achain then a = J.AttuneChain(c.id) end end
    a = a or J.AttuneChain(list[1].id)
    local CP = ns.Compat
    local key = a.item and CP and CP.ItemInfo and (CP.ItemInfo(a.item)) or a.key
    local keyIcon = a.item and CP and CP.ItemIcon and CP.ItemIcon(a.item) or MODES[4][3]
    local raid = J.ForeverRaid(a.name) and true or false
    y = pageHead(x0, y, W, keyIcon, a.name, (key or a.how or "Key") .. "  |  " .. (raid and "Raid attunement" or "Dungeon key"),
        a.complete and "Done" or string.format("%d / %d steps", a.done, a.of))
    if a.how then y = text(x0, y, W, a.how, T.C.muted, 11) end
    local members = type(d) == "table" and type(d.roster) == "table" and d.roster or {} -- ponytail: no guild attunement data ships yet; badges show when it does
    local g = J.GuildAtStep(members, a.id)
    local wide = W >= 620
    local TW = wide and math.floor(W * 0.5) or W
    local sel
    for i, x in ipairs(a.steps) do if x.id == s.astep then sel = i end end
    if not sel then for i, x in ipairs(a.steps) do if x.state == "next" or (not sel and x.state == "log") then sel = sel or i end end end
    sel = sel or 1
    local ty, top = y + 4, y + 4
    local function box(i, icon, title, sub, c, right, rightC, click, isSel)
        ty = line({ x = x0 + 24, y = ty, w = TW - 24, h = 34, size = 11, icon = icon, text = title, sub = sub, bg = c, right = right, rightColor = rightC, sel = isSel, click = click }) + 8
    end
    local W2 = ns.Way and ns.Way.ZONES or {}
    for i, x in ipairs(a.steps) do
        local gs = guildStep(d, x.id)
        local zone = gs and gs.z or (x.pt and W2[x.pt.map]) or nil
        local at = g.at[i]
        box(i, x.state == "done" and CHECK or QICON, i .. ". " .. x.n, "Quest" .. (zone and (" - " .. zone) or ""), STATE_C[x.state],
            at and ("|cff3399ff" .. #at .. " in guild|r") or nil, nil, function() s.astep = x.id; JV.Refresh() end, i == sel)
    end
    if a.item then
        box(#a.steps + 1, keyIcon, key or "Key", a.complete and "You have it" or "The key", a.complete and STATE_C.done or STATE_C.todo,
            g.has > 0 and ("|cff40ff40" .. g.has .. " have it|r") or nil, nil, function() s.astep = "key"; JV.Refresh() end, s.astep == "key")
    end
    local ln = pool("tile") -- the tree's spine
    pcall(ln.SetColorTexture, ln, 1, 1, 1, 0.18); ln:ClearAllPoints(); ln:SetPoint("TOPLEFT", x0 + 11, -(top + 17)); ln:SetSize(2, math.max(1, ty - top - 42))
    -- detail
    local rx, rw, ry = wide and (x0 + TW + 14) or x0, wide and (W - TW - 14) or W, wide and top or ty + 6
    if s.astep == "key" and a.item then
        ry = head(rx, ry, key or "Key", 14)
        ry = text(rx, ry, rw, a.complete and "Done" or "Open", a.complete and T.C.green or T.C.muted, 12)
        ry = head(rx, ry + 2, "Opens", 12); ry = text(rx, ry, rw, a.name, nil, 12)
        if a.how then ry = head(rx, ry + 2, "What it is", 12); ry = text(rx, ry, rw, a.how, nil, 12) end
        ry = head(rx, ry + 2, "In your guild (" .. g.has .. ")", 12)
        ry = text(rx, ry, rw, g.has > 0 and table.concat(g.haveNames, ", ") or "No guild data on this yet.", g.has > 0 and nil or T.C.muted, 12)
    else
        local x = a.steps[sel]
        if x then
            local gs = guildStep(d, x.id)
            ry = head(rx, ry, x.n, 14)
            ry = text(rx, ry, rw, x.state == "done" and "Done" or (x.state == "log" and "In your quest log" or (x.state == "next" and "Your next step" or "Open")),
                x.state == "next" and T.C.gold or (x.state == "done" and T.C.green or T.C.muted), 12)
            if x.lv or x.m then ry = text(rx, ry, rw, (x.m and ("Available from level " .. x.m) or "") .. (x.lv and ("   quest level " .. x.lv) or ""), T.C.muted, 11) end
            local what = (gs and gs.t) or x.text
            if what then ry = head(rx, ry + 2, "Objective", 12); ry = text(rx, ry, rw, what, nil, 12) end
            if x.pk or x.pt then
                ry = head(rx, ry + 2, "Starts at", 12); ry = text(rx, ry, rw, x.pk or (tostring(x.text or x.n) .. ((W2[x.pt.map] and (", " .. W2[x.pt.map])) or "")), nil, 12)
            end
            if x.tn then ry = head(rx, ry + 2, "Turn in", 12); ry = text(rx, ry, rw, x.tn, nil, 12) end
            if x.pt then
                local b = button(rx, ry, "Show on Map", 110, function() JV.ShowOnMap(x.pt) end); b.tip = "Open the world map with a pin and the arrow on it"
                local t = button(rx + 116, ry, "Track arrow", 100, function() if ns.Way and ns.Way.Set then pcall(ns.Way.Set, { x.pt }) end end); t.tip = "Point the arrow at this step"
                ry = ry + 24
            end
            local at = g.at[sel]
            if at then
                ry = head(rx, ry + 2, "Guild members at this step", 12)
                local names = {}
                for _, m in ipairs(at) do
                    local c = _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[m.class or ""]
                    names[#names + 1] = c and string.format("|cff%02x%02x%02x%s|r", c.r * 255, c.g * 255, c.b * 255, m.name) or m.name
                end
                ry = text(rx, ry, rw, table.concat(names, ", "), nil, 12)
            end
        end
    end
    ty = math.max(ty, ry) + 6
    return text(x0, ty, W, "|cff40c040Green|r = done, |cff4080ffblue|r = in your quest log, |cffd9a626gold|r = your next step, grey = not yet.", T.C.muted, 11)
end

-- F229 Item sets: the sets of the shipped tables (JournalSets.lua) with pieces owned, where each drops, bonuses when shipped, wishlist stars.
-- The sub-nav lists the picks (kind, started, wishlisted); the search box filters by set name.
local function setsPage(x0, y, W)
    local T, S, s = ns.Theme, ns.JournalSets, st()
    local ss = s.sets or {}
    s.sets = ss
    local jf = ns.GD.state.jf or {}
    local list = S.List({ q = jf.q, kind = ss.kind, started = ss.started, wished = ss.wished })
    local sel
    for _, r in ipairs(list) do if r.id == ss.sel then sel = r end end
    sel = sel or list[1]
    ss.sel = sel and sel.id or nil
    y = pageHead(x0, y, W, MODES[6][3], "Item sets", string.format("%.0f sets  |  pieces you own, where they drop, set bonuses", #list))
    if #list == 0 then return text(x0, y, W, ss.wished and "No set has a wishlisted piece." or "No set matches.", T.C.muted, 12) end
    local two = W >= 520
    local lw = two and math.floor(W * 0.42) or W
    local ly = y
    for _, r in ipairs(list) do
        local _, q, tex = itemInfo(r.first)
        ly = line({ x = x0, y = ly, w = lw, h = 28, icon = tex, quality = q, text = (r.wished > 0 and "* " or "") .. r.name, size = 11,
            color = sel and sel.id == r.id and T.C.gold or T.C.text, sub = S.KIND_NAME[r.kind], right = string.format("%.0f/%.0f", r.have, r.total),
            rightColor = (r.have == r.total and r.total > 0) and T.C.green or T.C.muted, bar = r.total > 0 and r.have / r.total or nil, sel = sel and sel.id == r.id,
            click = function() ss.sel = r.id; JV.Refresh() end }) + 2
    end
    local d = sel and S.Detail(sel.id)
    local rx, ry, rw = x0, ly + 8, W
    if two then rx, ry, rw = x0 + lw + 10, y, W - lw - 10 end
    if d then
        ry = line({ x = rx, y = ry, w = rw, h = 30, text = d.name, size = 14, color = T.C.gold, sub = S.KIND_NAME[d.kind] .. string.format("  |  %.0f of %.0f pieces owned", d.have, d.total) }) + 4
        for _, p in ipairs(d.pieces) do
            local name, q, tex = itemInfo(p.id)
            ry = line({ x = rx, y = ry, w = rw, h = 30, icon = p.icon or tex, quality = q, grey = p.owned,
                text = (p.fav and "* " or "") .. (name or ("item " .. p.id)), color = p.owned and T.C.muted or T.QualityColor(q or 1),
                sub = (p.slot ~= "" and (p.slot .. "  |  ") or "") .. (p.place or "Source not known yet"), right = p.owned and "owned" or "missing", rightColor = p.owned and T.C.green or T.C.muted,
                btnTex = p.inst and MAPICON or nil, btnTip = "Open " .. tostring(p.inst) .. " in the journal", btnClick = function() if p.inst then JV.Open(p.inst) end end,
                click = function() S.ToggleFav(p.id); JV.Refresh() end,
                enter = function(self) local tt = _G.GameTooltip; if tt then pcall(function() tt:SetOwner(self, "ANCHOR_RIGHT"); tt:SetHyperlink("item:" .. p.id)
                    tt:AddLine("Click: wishlist star", 0.6, 0.63, 0.68); tt:Show() end) end end }) + 2
        end
        if #d.bonuses > 0 then
            ry = head(rx, ry + 6, "Set bonuses", 12)
            for _, b in ipairs(d.bonuses) do ry = text(rx, ry, rw, "(" .. tostring(b.p) .. ") " .. tostring(b.text), b.on and T.C.green or T.C.muted, 11) end
        else
            ry = text(rx, ry + 4, rw, "No set bonus data ships for this set yet.", T.C.muted, 11)
        end
    end
    return math.max(ly, ry)
end

-- the list page for s.kind (not PvP): sub-nav + page; -> content height
local function drawList()
    local s, J = st(), ns.Journal
    local W = math.max(320, JV.Width(V.grid, 548))
    V.gchild:SetWidth(W)
    local ctx = {}
    if s.kind == "attune" then
        for _, c in ipairs(J.AttuneList()) do
            ctx[#ctx + 1] = { c.name, c.complete and ic(CHECK, 12) or (c.done .. "/" .. c.of), function() s.achain, s.astep = c.id, nil; JV.Refresh() end, s.achain == c.id }
        end
    end
    if s.kind == "sets" then
        local ss = s.sets or {}
        s.sets = ss
        local JS = ns.JournalSets
        local function pick(label, on, fn) ctx[#ctx + 1] = { label, "", function() fn(); ss.sel = nil; JV.Refresh(true) end, on } end
        pick("All", not ss.kind and not ss.started and not ss.wished, function() ss.kind, ss.started, ss.wished = nil, nil, nil end)
        for _, k in ipairs(JS.Kinds()) do pick(JS.KIND_NAME[k], ss.kind == k, function() ss.kind = ss.kind ~= k and k or nil end) end
        pick("Started", ss.started, function() ss.started = not ss.started or nil end)
        pick("Wishlisted", ss.wished, function() ss.wished = not ss.wished or nil end)
    end
    local wide = W >= 560
    local x0, y0, cw = wide and (NAVW + 12) or 0, wide and 0 or 26, wide and (W - NAVW - 12) or W
    local y, marks = y0, nil
    if s.kind == "history" then y = history(x0, y0, cw)
    elseif s.kind == "attune" then y = attunements(x0, y0, cw)
    elseif s.kind == "sets" then y = setsPage(x0, y0, cw)
    else y, marks = listTable(x0, y0, cw, s.kind) end
    for _, m in ipairs(marks or {}) do -- level brackets / raid sizes: a click scrolls to the group
        ctx[#ctx + 1] = { m[1], tostring(m[2]), function() local yy = m[3]; later(function() V.grid:SetVerticalScroll(yy) end) end }
    end
    local _, _, _, ny = nav(W, ctx)
    y = math.max(y, ny or 0)
    return y
end

local function drawGrid()
    local T = ns.Theme
    resetPools("card", "band", "line_g", "txt_g", "head_g", "btn_g", "tile_g")
    local s = st()
    if s.kind ~= "pvp" then
        V.none:Hide()
        local h = onGrid(drawList)
        V.gchild:SetHeight(math.max(1, h + 8))
        return 1
    end
    local cards = cardsFor(s.kind)
    local W = math.max(400, JV.Width(V.grid, 548))
    V.gchild:SetWidth(W)
    local x0 = 0
    if W >= 560 then x0 = NAVW + 12; onGrid(nav, W, {}); W = W - x0 end -- PvP keeps its cards, beside the same sub-nav
    local cw = math.floor((W - 6) / 2)
    local ch = math.max(80, math.min(105, math.floor(cw * 0.32)))
    local y, col = 0, 0
    for _, c in ipairs(cards) do
    if ns.FightReplay then ns.FightReplay.Hide() end
        if c.head then
            if col == 1 then y = y + ch + 6; col = 0 end
            local h = pool("band"); h:SetText(c.head); h:ClearAllPoints(); h:SetPoint("TOPLEFT", x0, -y - 2); h.line:Show()
            y = y + 20
        else
            local card = pool("card")
            card:ClearAllPoints(); card:SetSize(cw, ch); card:SetPoint("TOPLEFT", x0 + col * (cw + 6), -y)
            if not JV.Try("card " .. tostring(c.name), bindCard, card, c) then card:Show() end
            col = col + 1
            if col == 2 then col = 0; y = y + ch + 6 end
        end
    end
    if col == 1 then y = y + ch + 6 end
    V.gchild:SetHeight(math.max(1, y))
    V.none:SetShown(#cards == 0)
    V.none:SetText(s.wanted and "No dungeon here has loot your plan still wants" or "Nothing matches")
    return #cards
end

local function findCard(key)
    for _, kind in ipairs({ st().kind, "dungeon", "raid", "pvp" }) do
        local was = st().wanted
        st().wanted = nil
        local list = cardsFor(kind)
        st().wanted = was
        for _, c in ipairs(list) do if c.key == key then return c, kind end end
    end
end

local function drawDetail(c)
    local T, J, GD = ns.Theme, ns.Journal, ns.GD
    resetPools("line", "txt", "head", "btn", "tile", "sq", "pin")
    local s = st()
    local W = math.max(400, JV.Width(V.detail, 572) - 24)
    V.title:SetText(c.name)
    local sub = c.lv ~= "" and ("LV " .. c.lv) or ""
    if c.kind == "raid" then sub = sub .. (c.players and ("   " .. c.players .. " players") or "") end
    if c.size then sub = c.size .. "   " .. sub end
    V.subFn = c.kind == "raid" and function() return sub .. "   " .. JV.RaidClock(c.name) end or nil
    V.sub:SetText(V.subFn and V.subFn() or sub)
    local e = c.inst and J.Entrance(c.inst)
    V.loc:SetShown(e and ns.Way and ns.Way.Set and true or false)
    V.loc.fn = e and function() JV.ShowOnMap(e) end or nil
    local lfg = firstFn(c.kind == "pvp" and PVP_FN or LFG_FN)
    V.lfg:SetShown(lfg and true or false); V.lfg:SetText(c.kind == "pvp" and "Queue" or "LFG")
    V.lfg.fn = lfg and function() pcall(lfg) end or nil
    -- tabs
    local rm = c.kind == "raid" and J.RaidMap(c.name, GD.Data() and GD.Data().raids) or nil
    -- every floor (owner: Stratholme showed one): the guild data's floors; inside, the map follows the floor you stand on
    local dm = c.inst and J.DungeonMap(c.name, GD.Data() and GD.Data().floors) or nil
    local here = dm and J.FloorFor(dm)
    s.floor = s.floor or {}
    local fl, youAt = J.PickFloor(s.floor, c.name, here, dm and J.InInstance(), dm and dm.start) -- youAt: your last known floor (an unknown subzone keeps it)
    local art = c.inst and ((dm and dm.floors[fl] and dm.floors[fl].art) or J.MapArt(c.name) or (rm and rm.art))
    local shown = c.inst and { map = art and true or nil, bosses = true, quests = true } or {}
    if c.inst and not shown[s.tab or ""] then s.tab = "bosses" end
    local tx = 0
    for _, t in ipairs({ "map", "bosses", "quests" }) do
        local b = V.tabs[t]
        b:SetShown(shown[t] and true or false)
        if shown[t] then
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", V.detail, "TOPLEFT", tx, -44); tx = tx + 74
            if b.SetBackdropBorderColor then local col = s.tab == t and T.C.gold or T.C.border; b:SetBackdropBorderColor(col[1], col[2], col[3], 1) end
        end
    end
    local y = 0
    if c.inst then -- the checklist stays on top (owner: "Checklist before you enter <dungeon>")
        y = checklist(c, y, W) + 6
        if c.kind == "raid" then y = JV.RaidFactLines(c, y, W) end
        local kl = ns.Stats and ns.History and ns.Stats.DungeonLine(c.name, ns.History.Count(c.name)) -- F355: the game's count beside our run count
        if kl then y = text(0, y, W, kl, T.C.muted, 11) end
        if s.tab == "bosses" then y = bossesTab(c, y, W)
        elseif s.tab == "quests" then y = questsTab(c, y, W)
        elseif s.tab == "map" then
            if dm and dm.run then y = text(0, y, W, dm.run, T.C.muted, 11) end -- the guild's typical run (median of the owner's runs)
            if dm and #dm.floors > 1 then -- floor buttons with the client's floor names
                local x = 0
                for i, f in ipairs(dm.floors) do
                    local lbl = (i == fl and "> " or "") .. f.name .. (i == youAt and " (you)" or "")
                    local w = math.min(160, 14 + #lbl * 6)
                    if x + w > W then x = 0; y = y + 22 end
                    button(x, y, lbl, w, function() J.PickFloor(s.floor, c.name, J.FloorFor(dm), J.InInstance(), dm.start); s.floor[c.name].pick = i end) -- take in a floor change since the last draw first, so the click sticks
                    x = x + w + 4
                end
                y = y + 24
            end
            local routes, stops, rt = dm and dm.routes or {}, nil, nil
            s.route = s.route or {}
            if #routes > 0 then
                local ri = s.route[c.name] or 0
                rt = routes[ri]
                button(0, y, "Route: " .. (rt and rt.name or "bosses only"), 200, function() s.route[c.name] = (ri + 1) % (#routes + 1) end)
                y = y + 24
            end
            local list = {}
            if rt then
                stops = {}
                for _, st in ipairs(rt.steps) do
                    local qs = J.StepState(st)
                    if qs ~= "done" then
                        list[#list + 1] = { st = st, qs = qs }
                        if st.floor == fl and st.x and st.kind ~= "quest" then stops[#stops + 1] = { n = #list, x = st.x, y = st.y, text = st.text } end
                    end
                end
            end
            local me
            local f = dm and dm.floors[fl]
            if here and f and f.uiMap and _G.C_Map then
                local pos = J.FloorProbe()
                if pos.mapX and pos.uiMap == f.uiMap then me = { x = pos.mapX, y = pos.mapY } end -- only x/y measured on this floor's map
            end
            local party = here and f and f.uiMap and ns.Positions and ns.Positions.PartyDots and ns.Positions.PartyDots(f.uiMap) or nil
            local DP, bp = ns.DungeonPins, dm and dm.pins or (rm and rm.pins)
            local ex = DP and { marks = dm and DP.QuestMarks(dm) or {}, states = DP.BossStates(bp, c.inst), pings = DP.Recent(c.name), dungeon = c.name } or nil
            y = mapTab(c, y, W, art, bp, fl, stops, me, party, ex)
            local nextAt -- "where am I?": the arrow marks the first step on the floor you stand on
            local at = youAt or fl -- no floor detected (one map id for several levels): the level you picked
            for n, e in ipairs(list) do if at and e.st.floor == at then nextAt = n; break end end
            local RF = ns.RouteFollow -- F405: follow the route stop by stop (marker through the Pin arbiter outside instances)
            s.follow = s.follow or {}
            local fw = s.follow[c.name]
            if fw and (not rt or fw.route ~= rt.name) then pcall(RF.Stop, fw); fw, s.follow[c.name] = nil, nil end
            if RF and rt then
                if fw then
                    pcall(RF.Update, fw, dm, me)
                    pcall(RF.Place, fw, dm)
                    local cur = RF.Current(fw)
                    y = text(0, y, W, cur and ("Next stop " .. fw.i .. "/" .. #fw.stops .. ": " .. tostring(cur.text)) or "Route finished", T.C.gold, 11) + 2
                    button(0, y, "Stop", 60, function() RF.Stop(fw); s.follow[c.name] = nil end)
                    button(66, y, "Next", 60, function() RF.Next(fw) end)
                    button(132, y, "Back", 60, function() RF.Back(fw) end)
                    y = y + 24
                    nextAt = nil
                    for n, e in ipairs(list) do if cur and e.st == cur then nextAt = n; break end end
                else
                    button(0, y, "Follow this route", 150, function() local ok, f = pcall(RF.Start, dm, s.route[c.name], { inst = c.inst }); s.follow[c.name] = ok and f or nil end)
                    y = y + 24
                end
            end
            s.drawer = s.drawer or {} -- F159 route drawer: the steps fold away under one button (open by default)
            local open = s.drawer[c.name] ~= false
            if #list > 0 then button(0, y, (open and "Hide" or "Show") .. " route steps (" .. #list .. ")", 170, function() s.drawer[c.name] = not open end); y = y + 22 end
            for n, e in ipairs(open and list or {}) do -- the route as steps; floor changes in gold, quests in your log marked, our hint under each step
                local st = e.st
                y = text(0, y, W, (n == nextAt and "-> " or "") .. n .. ". " .. st.text .. (e.qs == "active" and "  (in your quest log)" or ""), st.kind == "floor" and T.C.gold or st.kind == "quest" and T.C.muted or nil, 11) - 2
                if st.hint then y = text(14, y, W - 14, st.hint, T.C.muted, 10) - 2 end
            end
        end
    else
        y = pvpDetail(c, y, W)
    end
    V.body:SetWidth(W); V.body:SetHeight(math.max(1, y + 8))
end

-- the overlay is up unless the old list has something to show: item search with no dungeon of that name, Favourites, the trophy/run focus
function JV.Covering()
    local GD = ns.GD
    if not V or not GD.Data() then return false end
    local jf = GD.state.jf or {}
    if jf.fav or type(GD.state.sec) == "string" then return false end -- sec: RunCard.lua trophy/run focus (a key; {} at start)
    local k = st().kind
    if (jf.q or "") ~= "" then -- item search: the old list when no dungeon / raid (name, zone or boss) matches
        if k == "pvp" and #cardsFor(k) == 0 then return false end
        if (k == "dungeon" or k == "raid") and #ns.Journal.ListRows(cardsFor(k, true), k, { q = jf.q }) == 0 then return false end
    end
    return true
end

-- F405: only the followed route of the drawn dungeon on the Map tab keeps its pin request; any other (tab, dungeon, list, hidden) lets go
local function stopFollow(keep)
    local s = st()
    for name, fw in pairs(s.follow or {}) do
        if name ~= keep then pcall(ns.RouteFollow.Stop, fw); s.follow[name] = nil end
    end
end
function JV.Refresh(scrollTop)
    if not V then return end
    JV.Try("JournalView.Refresh", function()
        local on = JV.Covering()
        V.f:SetShown(on)
        V.sel:SetShown(ns.GD.Data() and true or false)
        if not on then stopFollow(nil); return end
        local s = st()
        for k, b in pairs(V.kinds) do if b.SetBackdropBorderColor then local col = s.kind == k and ns.Theme.C.gold or ns.Theme.C.border; b:SetBackdropBorderColor(col[1], col[2], col[3], 1) end end
        V.wantBtn:SetText(s.wanted and "Wanted: on" or "Wanted only")
        local c = s.open and findCard(s.open)
        stopFollow(c and s.tab == "map" and c.name or nil)
        if c then
            V.grid:Hide(); V.detail:Show()
            drawDetail(c)
            if scrollTop then V.dscroll:SetVerticalScroll(0) end
        else
            s.open = nil
            V.detail:Hide(); V.grid:Show()
            drawGrid()
            if scrollTop then V.grid:SetVerticalScroll(0) end
        end
        if V.v and V.v.head then V.v.head:SetText(c and "" or ({ dungeon = "Dungeons & Raids", raid = "Dungeons & Raids", history = "Dungeons & Raids", attune = "Dungeons & Raids", sets = "Dungeons & Raids", pvp = "Battlegrounds and honor" })[s.kind]) end
    end)
end
JV.Refresh = ns.Theme.Serial(JV.Refresh) -- same guard as Where next: one render at a time

-- open one instance's detail from elsewhere (the Drop list's "open in Dungeons" lines); name = the plan's zone name
function JV.Open(name)
    local s = st()
    local J = ns.Journal
    local want = J.NameKeys(name)[1]
    local c, ck
    for _, kind in ipairs({ "dungeon", "raid" }) do
        for _, x in ipairs(cardsFor(kind)) do
            local k = x.name and J.NameKeys(x.name)
            if not c and k and (k[1] == want or k[2] == want) then c, ck = x, kind end
        end
    end
    if ck then s.kind = ck end
    s.open, s.tab, s.boss = c and c.key or nil, "bosses", c and c.wanted and "wanted" or nil
    local GD = ns.GD
    if GD.state.jf then GD.state.jf.fav, GD.state.jf.q = nil, "" end
    GD.state.sec = nil
    if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "gdungeons") end
    JV.Refresh(true)
end

-- PvP vendors: what they sell and for what goes to TorporSimDB.pvpShop (Journal.ReadMerchant) so the reward lists show real costs
local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end -- Governor.lua breaker
do
    local okf, fr = pcall(_G.CreateFrame, "Frame")
    if okf and fr and fr.RegisterEvent then
        pcall(fr.RegisterEvent, fr, "MERCHANT_SHOW")
        -- floor changes: the open Map tab follows you; leaving an instance forgets the floor picks (J.PickFloor)
        for _, e in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do pcall(fr.RegisterEvent, fr, e) end
        fr:SetScript("OnEvent", GW("JournalView", function(_, ev)
            if ev == "MERCHANT_SHOW" then local GD = ns.GD; return ns.Journal.ReadMerchant(nil, GD and GD.Data and GD.Data()) end
            local s = st()
            if type(s.floor) == "table" and not ns.Journal.InInstance() then for n in pairs(s.floor) do ns.Journal.PickFloor(s.floor, n, nil, false) end end
            if V and V.detail and V.detail.IsVisible and V.detail:IsVisible() and s.tab == "map" then (ns.DungeonPins and ns.DungeonPins.Redraw or JV.Refresh)() end -- F159: held in combat
        end))
    end
end

-- built by GuildTabs.lua's Dungeons page: v = its view (head line, toolbar with the search box)
function JV.Attach(v, pane)
    local T = ns.Theme
    V = { v = v, pools = {} }
    if v.search and type(v.search.Instructions) == "table" then pcall(v.search.Instructions.SetText, v.search.Instructions, "Search dungeons, items...") end
    -- top right: Wanted only (Dungeons | Raids | History | Attunements | PvP are the list pages' left sub-nav)
    V.sel = _G.CreateFrame("Frame", nil, pane); V.sel:SetSize(300, 20); V.sel:SetPoint("TOPRIGHT", -22, 0) -- inside the page like the list's right edge, not on the window border
    V.kinds = {}
    local x = 0
    V.wantBtn = T.Button(V.sel, "Wanted only", 86, function() local s = st(); s.wanted = not s.wanted or nil; s.open = nil; JV.Refresh(true) end, false, 20)
    V.wantBtn:SetPoint("TOPLEFT", x + 6, 0)
    V.wantBtn.tip = "Only places with loot your imported plan still wants, most EP to gain first"
    V.guideBtn = T.Button(V.sel, "Blizzard's guide", 104, function() JV.GuideSwitch() end, false, 20)
    V.guideBtn:SetPoint("TOPLEFT", x + 6 + 86 + 4, 0)
    V.guideBtn.tip = "Open the game's Adventure Guide instead (this visit only)"
    V.sel:SetWidth(x + 6 + 86 + 4 + 104)
    if v.head then v.head:SetPoint("RIGHT", pane, "RIGHT", -(x + 122 + 108), 0) end
    -- the overlay: covers the old list below the toolbar
    local f = T.Panel(pane, T.C.bg, T.C.bg)
    f:SetPoint("TOPLEFT", 0, -52); f:SetPoint("BOTTOMRIGHT", 0, 0)
    f:EnableMouse(true) -- clicks and hover stay off the list underneath
    f:SetFrameLevel((tonumber(pane.GetFrameLevel and pane:GetFrameLevel()) or 1) + 20)
    V.f = f
    local function scroller(parent)
        local ok, sf = pcall(_G.CreateFrame, "ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
        if not ok then sf = _G.CreateFrame("ScrollFrame", nil, parent) end
        local child = _G.CreateFrame("Frame", nil, sf); child:SetSize(540, 1)
        sf:SetScrollChild(child)
        sf:EnableMouseWheel(true)
        sf:SetScript("OnMouseWheel", function(self, d)
            local max = math.max(0, (tonumber(child:GetHeight()) or 0) - (tonumber(self:GetHeight()) or 0))
            self:SetVerticalScroll(math.max(0, math.min(max, (tonumber(self:GetVerticalScroll()) or 0) - d * 40)))
        end)
        return sf, child
    end
    V.grid, V.gchild = scroller(f)
    V.grid:SetPoint("TOPLEFT", 0, 0); V.grid:SetPoint("BOTTOMRIGHT", -22, 0)
    V.none = T.Text(f, "", T.C.muted, true); V.none:SetPoint("TOP", 0, -40)
    -- detail: back arrow, title, LV line, Show location / LFG, tabs, scroll body
    local d = _G.CreateFrame("Frame", nil, f); d:SetAllPoints(); V.detail = d
    local back = T.Button(d, "<", 24, function() st().open = nil; JV.Refresh(true) end, false, 22); back:SetPoint("TOPLEFT", 0, 0)
    back.tip = "Back to the list"
    V.title = T.Heading(d, "", 15); V.title:SetPoint("TOPLEFT", 32, -1)
    V.sub = T.Text(d, "", T.C.muted); V.sub:SetPoint("TOPLEFT", 32, -22)
    local acc, live, J = 0, 0, ns.Journal
    d:SetScript("OnUpdate", GW("JournalView", function(_, el) -- live countdown in the header (once a second); skipped while the breaker is open
        acc = acc + (tonumber(el) or 0)
        if acc < 1 then return end
        acc = 0
        if V.subFn then V.sub:SetText(V.subFn()) end
        live = live + 1 -- F160: inside, the Map tab redraws every 3 s so your dot and the group's dots move
        if live >= 3 and st().tab == "map" and st().open and J.InInstance() then live = 0; (ns.DungeonPins and ns.DungeonPins.Redraw or JV.Refresh)() end -- F159: held in combat
    end)) -- no frame to hide: d is the whole detail pane
    V.lfg = T.Button(d, "LFG", 60, function(self) if self.fn then self.fn() end end, false, 20); V.lfg:SetPoint("TOPRIGHT", -22, 0)
    V.lfg.tip = "Open the game's group finder"
    V.loc = T.Button(d, "Show location", 96, function(self) if self.fn then self.fn() end end, true, 20); V.loc:SetPoint("RIGHT", V.lfg, "LEFT", -4, 0)
    V.loc.tip = "Waypoint to the entrance"
    V.tabs = {}
    for _, t in ipairs({ { "map", "Map" }, { "bosses", "Bosses" }, { "quests", "Quests" } }) do
        V.tabs[t[1]] = T.Button(d, t[2], 70, function() st().tab = t[1]; JV.Refresh(true) end, false, 20)
    end
    V.dscroll, V.body = scroller(d)
    V.dscroll:SetPoint("TOPLEFT", 0, -68); V.dscroll:SetPoint("BOTTOMRIGHT", -22, 0)
    if pane.HookScript then
        pane:HookScript("OnSizeChanged", function() if V.f:IsShown() then JV.Refresh() end end)
        pane:HookScript("OnHide", function() stopFollow(nil) end)
        pane:HookScript("OnShow", function() later(function() JV.Refresh() end) end) -- the real width exists after the first layout pass
    end
    later(function() JV.Refresh() end)
    JV.Refresh(true)
    return V
end
---------------------------------------------------------------- F315: the Adventure Guide key opens ours (Forever's EncounterJournal has 0 tiers)
-- Swap (F306) "hide" mode on EncounterJournal when that frame shows; the key itself (ToggleEncounterJournal) is post-hooked with
-- hooksecurefunc, so the game's function runs untouched. Key again closes ours; "Blizzard's guide" (toolbar) hands over for this visit and
-- the same button on ours or Settings > Windows "Use Blizzard's adventure guide" gives it back.
local function clock() local f = _G.GetTime; return type(f) == "function" and tonumber(f()) or now() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
JV.guide, JV.guideAt = false, -1
local function useBlizz() return ns.Swap and ns.Swap.UseBlizzard("journal") or false end
-- the Dungeons & Raids page opens (what the key shows)
function JV.Show()
    if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "gdungeons") end
    JV.Refresh(true)
end
function JV.GuideOpen() local f = ns.UI and ns.UI.frame; return JV.guide and f and f:IsShown() and true or false end
function JV.OpenGuide()
    if useBlizz() then return false end
    if not JV.guide then JV.guideAt = clock() end
    JV.guide = true
    JV.Show()
    local f = ns.UI and ns.UI.frame
    if f and f.HookScript and not JV.hookedHide then
        JV.hookedHide = true
        f:HookScript("OnHide", function() JV.guide = false; if not JV.swapping and ns.Swap then ns.Swap.Restore("journal") end end)
    end
    return true
end
function JV.CloseGuide()
    JV.guide = false
    local f = ns.UI and ns.UI.frame
    if f and f:IsShown() then JV.swapping = true; pcall(f.Hide, f); JV.swapping = false end -- programmatic close: never a Swap.Restore
end
-- the key: ours open (not from this very press) closes, else opens; Blizzard's chosen: theirs only
function JV.OnGuideKey()
    if useBlizz() then return end
    if JV.GuideOpen() and JV.guideAt < clock() then JV.CloseGuide() else JV.OpenGuide() end
end
-- the switch button: Blizzard's guide for this visit (ours closes), or ours again
function JV.GuideSwitch()
    if ns.Swap then ns.Swap.Switch("journal") end
    if useBlizz() then
        JV.CloseGuide()
        local ej = _G.EncounterJournal -- Swap may already have re-shown it: a second toggle would close it again
        if not inCombat() and not (ej and ej.IsShown and ej:IsShown()) and type(_G.ToggleEncounterJournal) == "function" then pcall(_G.ToggleEncounterJournal) end
    else
        JV.OpenGuide()
    end
end
local hookedKey
local function hookKey()
    if hookedKey or type(_G.ToggleEncounterJournal) ~= "function" or type(_G.hooksecurefunc) ~= "function" then return end
    hookedKey = true
    _G.hooksecurefunc("ToggleEncounterJournal", function() pcall(JV.OnGuideKey) end)
end
hookKey()
if ns.Swap then
    ns.Swap.Register("journal", { frame = "EncounterJournal", label = "adventure guide", mode = "hide",
        show = function() if not JV.GuideOpen() then JV.OpenGuide() end end, -- twice is fine; the key's post-hook decides open or close
        hide = function() JV.CloseGuide() end })
end
if _G.CreateFrame then
    pcall(function()
        local ev = _G.CreateFrame("Frame")
        pcall(ev.RegisterEvent, ev, "ADDON_LOADED")
        ev:SetScript("OnEvent", function() hookKey() end)
    end)
end
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("journal.guide", { kind = "action", desc = "Open TorporSim's Dungeons & Raids journal (the Adventure Guide)",
        run = function() if not JV.OpenGuide() then error("the player uses Blizzard's adventure guide", 0) end return true end })
    TL.Register("journal.switch", { kind = "action", desc = "Switch between TorporSim's journal and Blizzard's Adventure Guide for this visit",
        run = function() JV.GuideSwitch(); return true end })
end

-- /tsim floorprobe: logs what the client gives on this floor (instance + map ids, uiMap, map x/y, world x/y/z) to TorporSimDB.floorProbe
-- and chat, so the owner can check inside an instance whether Forever gives a real Z (the floor pick falls back to the uiMap / subzone)
local UI = ns.UI
if UI and UI.Slash then
    local old = UI.Slash
    UI.Slash = function(msg)
        local w = tostring(msg or ""):match("^%s*(%S+)")
        if w and w:lower() == "floorprobe" then
            local p = ns.Journal.FloorProbe()
            if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
            local log = _G.TorporSimDB.floorProbe or {}
            _G.TorporSimDB.floorProbe = log
            log[#log + 1] = p
            while #log > 200 do table.remove(log, 1) end
            local f = function(v) return v == nil and "nil" or tostring(v) end
            print(("TorporSim floor probe: %s (%s, instance map %s) uiMap %s group %s | map %s, %s | world %s, %s, Z %s | %s"):format(f(p.instance), f(p.instanceType), f(p.instanceMap),
                f(p.uiMap), f(p.mapGroup), f(p.mapX), f(p.mapY), f(p.worldX), f(p.worldY), f(p.z), f(p.subzone)))
            return
        end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UI.Slash end
    if type(UI.Commands) == "table" then
        UI.Commands[#UI.Commands + 1] = { "Settings", { "floorprobe" }, "/tsim floorprobe", "log what the game gives on this floor (instance, map ids, x/y/Z) for the dungeon maps", function() return UI.Slash("floorprobe") end }
    end
end
return JV
