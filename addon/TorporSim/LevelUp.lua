-- TorporSim: a short golden burst (owner art levelup_burst.tga) with the new level in the centre on PLAYER_LEVEL_UP.
-- Scale + fade over ~1.5 s through an AnimationGroup (no OnUpdate); reduce motion = shown still, hidden by a timer. Setting "levelBurst" (default on).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local LU = {}
ns.LevelUp = LU
LU.SECS = 1.5

function LU.Enabled()
    local S = ns.Settings
    return not (S and S.Get) or S.Get("levelBurst") ~= false
end

LU.CARD_W, LU.NAME_W, LU.VAL_W = 400, 170, 96 -- T.Row: 8 + icon 16 + 6 + name + 6 + sub + 6 + val + 8
LU.MAX_WEAR, LU.MAX_SPELLS = 5, 4
LU.CARD_SECS = 30 -- the card waits for a click or this long
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local function NS(v) if ns.NoSecret then return ns.NoSecret(v) end return v end
local function more(n) return string.format(L["+%.0f more"], n) end
local function pc(f, ...) if type(f) ~= "function" then return nil end local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 11) end end

-- F388: what the new level opened. Every part is optional (Level / Log may be missing or fail): -> { wear, ups, train | nil }
-- wear = bag items that need exactly this level and the class can wear; ups = the 3 best gear upgrades whose level need is this level
-- (Level.Rows); train = Log.TrainNext's spells to train now (F042) with their total cost.
function LU.Card(level)
    level = tonumber(level) or 0
    local card = { level = level, wear = {}, ups = {}, train = nil }
    local LV = ns.Level
    local function info(id)
        local nm, _, q, _, req, _, _, _, _, icon = pc(ns.Compat and ns.Compat.ItemInfo, id)
        return NS(nm), NS(q), tonumber(NS(req)), NS(icon)
    end
    pcall(function()
        if not (LV and ns.ScanContainers and ns.BagIDs) then return end
        local db, cls, seen = LV.DB(), LV.PlayerClass(), {}
        for _, it in ipairs(ns.ScanContainers(ns.BagIDs(), "bag") or {}) do
            local id, rec = it.id, db[it.id]
            if rec and not seen[id] then
                local nm, q, req, icon = info(id)
                if (req or rec.lvl) == level and LV.Legal(rec, cls, level) then
                    seen[id] = true
                    card.wear[#card.wear + 1] = { id = id, name = nm or ("item " .. id), icon = icon, quality = q, slot = rec.slot }
                end
            end
        end
        table.sort(card.wear, function(a, b) return a.id < b.id end)
    end)
    pcall(function()
        if not LV then return end
        local list = {}
        for _, r in ipairs(LV.Rows(level) or {}) do
            local b = r.best
            if b and tonumber(b.lvl) == level then list[#list + 1] = { id = b.id, slotName = r.slotName, gain = b.gain or 0, pct = b.pct, row = r } end
        end
        table.sort(list, function(a, b) if a.gain ~= b.gain then return a.gain > b.gain end return a.id < b.id end)
        for i = 1, math.min(3, #list) do
            local u = list[i]
            local nm, q, _, icon = info(u.id)
            u.name, u.quality, u.icon, u.row = nm or ("item " .. u.id), q, icon, nil
            card.ups[i] = u
        end
    end)
    pcall(function()
        local money = tonumber(NS(pc(_G.GetMoney))) or 0
        local p = ns.Log and ns.Log.TrainNext(level, money)
        if not p then return end
        local rows = {}
        for _, r in ipairs(p.rows or {}) do
            if (tonumber(r.level) or 0) <= level then
                local sp = _G.C_Spell
                rows[#rows + 1] = { name = r.name, rank = r.rank, cost = tonumber(r.cost) or 0, level = r.level,
                    icon = r.spellId and sp and NS(pc(sp.GetSpellTexture, r.spellId)) or nil }
            end
        end
        if #rows > 0 then card.train = { n = tonumber(p.nowN) or #rows, cost = tonumber(p.nowCost) or 0, rows = rows } end
    end)
    return card
end

local function empty(c) return #c.wear == 0 and #c.ups == 0 and not c.train end

-- plain-text lines of a card (tests, chat fallback); no glyphs the game font lacks, %.0f not %d
function LU.CardLines(c)
    local out = {}
    if #c.wear > 0 then
        out[#out + 1] = L["Now wearable from your bags"]
        for i, w in ipairs(c.wear) do if i > LU.MAX_WEAR then break end out[#out + 1] = w.name end
        if #c.wear > LU.MAX_WEAR then out[#out + 1] = more(#c.wear - LU.MAX_WEAR) end
    end
    if #c.ups > 0 then
        out[#out + 1] = L["Upgrades this level opened"]
        for _, u in ipairs(c.ups) do out[#out + 1] = string.format("%s - %s +%.1f", u.name, tostring(u.slotName or ""), u.gain or 0) end
    end
    if c.train then
        out[#out + 1] = string.format(L["Spells to train (%.0f)"], c.train.n)
        for i, r in ipairs(c.train.rows) do
            if i > LU.MAX_SPELLS then break end
            out[#out + 1] = string.format("%s %s - %.0f copper", r.name or "", r.rank or "", r.cost)
        end
        if c.train.n > LU.MAX_SPELLS then out[#out + 1] = more(c.train.n - LU.MAX_SPELLS) end
    end
    return out
end

-- F090 (blackthornes-farmer 3.10): the burst's second line(s): class spells waiting at the trainer (from the last trainer visit,
-- Butler) and the time the finished level took (TorporSimCharDB.levels[n], Session.lua). Nothing known = no line.
local function hm(sec)
    sec = math.floor(sec + 0.5)
    if sec >= 3600 then return string.format("%dh%02dm", sec / 3600, sec % 3600 / 60) end
    if sec >= 60 then return string.format("%dm%02ds", sec / 60, sec % 60) end
    return sec .. "s"
end
function LU.Lines(level)
    level = tonumber(level)
    local out = {}
    if not level then return out end
    local B = ns.Butler
    local ok, tr = pcall(function() return B and B.Trainer and B.Trainer() end)
    if ok and tr and type(tr.services) == "table" and B.SpellsToTrain then
        local ok2, now = pcall(B.SpellsToTrain, tr.services, level)
        if ok2 and now and now.n > 0 then out[#out + 1] = string.format("%d %s", now.n, now.n == 1 and "spell to train" or "spells to train") end
    end
    local c = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB.levels
    local took = type(c) == "table" and tonumber(c[level - 1])
    if took and took > 0 then out[#out + 1] = string.format("Level %d took %s", level - 1, hm(took)) end
    return out
end

local frame
local function build()
    local T = ns.Theme
    if frame or not (T and _G.CreateFrame and _G.UIParent) then return frame end
    local f = _G.CreateFrame("Frame", nil, _G.UIParent)
    f:SetSize(LU.CARD_W, 256); f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 120); f:SetFrameStrata("FULLSCREEN_DIALOG"); f:EnableMouse(false)
    -- the burst animates on its own child so the card under it does not scale or fade with it
    local b = _G.CreateFrame("Frame", nil, f)
    b:SetSize(256, 256); b:SetPoint("TOP", f, "TOP", 0, 0); b:EnableMouse(false)
    b.art = b:CreateTexture(nil, "BACKGROUND"); b.art:SetAllPoints(); b.art:SetTexture(T.MEDIA .. "levelup_burst.tga")
    b.num = T.Heading(b, "", 44); b.num:SetPoint("CENTER"); b.num:SetJustifyH("CENTER")
    f.sub = T.Text(b, "", T.C.muted); f.sub:SetPoint("TOP", b.num, "BOTTOM", 0, -8); f.sub:SetJustifyH("CENTER") -- F090 lines
    if b.CreateAnimationGroup then
        local ag = b:CreateAnimationGroup()
        local sc = ag:CreateAnimation("Scale"); sc:SetDuration(LU.SECS); sc:SetOrder(1)
        if sc.SetScaleFrom then sc:SetScaleFrom(0.6, 0.6); sc:SetScaleTo(1.2, 1.2) elseif sc.SetScale then sc:SetScale(2, 2) end
        local al = ag:CreateAnimation("Alpha"); al:SetFromAlpha(1); al:SetToAlpha(0); al:SetDuration(LU.SECS); al:SetOrder(1)
        ag:SetScript("OnFinished", function() LU.BurstDone() end)
        b.ag = ag
    end
    f.burst = b
    local card = _G.CreateFrame("Button", nil, f, "BackdropTemplate")
    card:SetSize(LU.CARD_W, 60); card:SetPoint("TOP", f, "TOP", 0, -200)
    T.Backdrop(card, T.C.bg, T.C.gold)
    card:EnableMouse(true)
    card:SetScript("OnClick", function() LU.Dismiss() end)
    pcall(function() T.EscClose(card) end) -- Esc closes it (not UISpecialFrames: taint, see F221)
    card.rows, card.heads = {}, {}
    card:Hide()
    f.card = card
    frame = f
    return f
end
function LU.Frame() return frame end
function LU.HasCard() return frame ~= nil and frame.card ~= nil and frame.card.shown == true and frame.hasCard == true end

function LU.Dismiss()
    if not frame then return end
    frame.gen = (frame.gen or 0) + 1
    frame.card:Hide(); frame.burst:Hide(); frame:Hide()
    frame.hasCard = false
end
-- the burst ended: the frame goes with it unless the card is waiting for a click
function LU.BurstDone()
    if not frame then return end
    frame.burst:Hide()
    if not frame.hasCard then frame:Hide() end
end

local function fill(f, c)
    local T, card = ns.Theme, f.card
    local ri, hi, y = 0, 0, -8
    local function head(text)
        hi = hi + 1
        local h = card.heads[hi]
        if not h then h = T.Text(card, "", T.C.gold); card.heads[hi] = h end
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", card, "TOPLEFT", 10, y); h:SetText(text); h:Show()
        y = y - 16
    end
    local function row(icon, quality, name, sub, val)
        ri = ri + 1
        local r = card.rows[ri]
        if not r then
            r = T.Row(card, 22); card.rows[ri] = r
            r.name:SetWidth(LU.NAME_W); r.val:SetWidth(LU.VAL_W)
            r:SetScript("OnClick", function() LU.Dismiss() end)
        end
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", card, "TOPLEFT", 0, y); r:SetPoint("TOPRIGHT", card, "TOPRIGHT", 0, y)
        r.icon:SetItem(icon, quality); r.name:SetText(name); r.sub:SetText(sub or ""); r.val:SetText(val or ""); r:Show()
        y = y - 22
    end
    if #c.wear > 0 then
        head(L["Now wearable from your bags"])
        for i, w in ipairs(c.wear) do
            if i > LU.MAX_WEAR then break end
            row(w.icon, w.quality, w.name, w.slot and L[w.slot] or "", "")
        end
        if #c.wear > LU.MAX_WEAR then row(nil, nil, more(#c.wear - LU.MAX_WEAR), "", "") end
    end
    if #c.ups > 0 then
        head(L["Upgrades this level opened"])
        for _, u in ipairs(c.ups) do row(u.icon, u.quality, u.name, u.slotName, string.format("+%.1f", u.gain or 0)) end
    end
    if c.train then
        head(string.format(L["Spells to train (%.0f)"], c.train.n))
        for i, r in ipairs(c.train.rows) do
            if i > LU.MAX_SPELLS then break end
            row(r.icon, nil, r.name or "", r.rank, T.Coin and T.Coin(r.cost) or "")
        end
        if c.train.n > LU.MAX_SPELLS then row(nil, nil, more(c.train.n - LU.MAX_SPELLS), "", "") end
        -- on-screen only: the shortfall is computed here from the player's own money and never leaves this frame
        local short = math.max(0, c.train.cost - (tonumber(NS(pc(_G.GetMoney))) or 0))
        row(nil, nil, L["Total"], short > 0 and string.format(L["%s short"], T.Coin and T.Coin(short) or "") or "", T.Coin and T.Coin(c.train.cost) or "")
    end
    for i = ri + 1, #card.rows do card.rows[i]:Hide() end
    for i = hi + 1, #card.heads do card.heads[i]:Hide() end
    card:SetHeight(-y + 8)
end

-- the played-time answer arrives after the burst opened: add the "level took" line to a burst that is still up
function LU.Refresh(level)
    if frame and frame.sub and frame:IsShown() and tonumber(level) == tonumber(frame.level) then frame.sub:SetText(table.concat(LU.Lines(level), "\n")) end
end

-- -> true when the burst was shown
function LU.OnLevel(level)
    if not LU.Enabled() then return false end
    local f = build()
    if not f then return false end
    f.gen, f.level = (f.gen or 0) + 1, tonumber(level)
    local gen = f.gen
    f.burst.num:SetText(tostring(tonumber(level) or ""))
    if f.sub then f.sub:SetText(table.concat(LU.Lines(level), "\n")) end
    f:SetAlpha(1); f.burst:SetAlpha(1); f:Show(); f.burst:Show()
    local ok, c = pcall(LU.Card, level)
    f.hasCard = false
    f.card:Hide()
    if ok and c and not empty(c) and pcall(fill, f, c) then
        f.hasCard = true; f.card:Show()
        if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(LU.CARD_SECS, function() if f.gen == gen then LU.Dismiss() end end) end
    end
    local reduce = ns.Settings and ns.Settings.Get and ns.Settings.Get("reduceMotion")
    if f.burst.ag then f.burst.ag:Stop() end
    if f.burst.ag and not reduce then f.burst.ag:Play()
    elseif _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(LU.SECS, function() if f.gen == gen then LU.BurstDone() end end)
    elseif f.hasCard then f.burst:Hide() -- nothing can end the burst: hide it now, the card waits for a click
    else LU.Dismiss() end
    return true
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("PLAYER_LEVEL_UP")
        f:SetScript("OnEvent", function(_, _, lv) pcall(LU.OnLevel, lv) end)
        LU.frame = f
    end)
end
return LU
