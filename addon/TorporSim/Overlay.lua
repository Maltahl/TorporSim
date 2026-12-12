-- TorporSim: CharacterFrame badges + side panel, loot/roll/bag highlight, upgrade notice (spec 3, 5), quest reward picker.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local O = {}
ns.Overlay = O

local SLOTBTN = { [1] = "CharacterHeadSlot", [2] = "CharacterNeckSlot", [3] = "CharacterShoulderSlot", [15] = "CharacterBackSlot",
    [5] = "CharacterChestSlot", [9] = "CharacterWristSlot", [10] = "CharacterHandsSlot", [6] = "CharacterWaistSlot",
    [7] = "CharacterLegsSlot", [8] = "CharacterFeetSlot", [11] = "CharacterFinger0Slot", [12] = "CharacterFinger1Slot",
    [13] = "CharacterTrinket0Slot", [14] = "CharacterTrinket1Slot", [16] = "CharacterMainHandSlot",
    [17] = "CharacterSecondaryHandSlot", [18] = "CharacterRangedSlot" }
local COLORS = { green = { 0, 1, 0, 1 }, yellow = { 1, 0.82, 0, 1 }, red = { 1, 0.1, 0.1, 1 } }

local function ui() local d = _G.TorporSimDB; return d and d.ui or {} end
local function opt(k, default) local v = ui()[k]; if v == nil then return default end return v end
local function shopOn() local S = ns.Settings; return not (S and S.Get) or S.Get("shopMarks") ~= false end -- F242 merchant/AH marks
local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...) local ok, a, b, c, d, e, g, h = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(g), NS(h) end end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function fmt(g) return string.format("%+.1f", g) end

-- green: wearing #1; yellow: wearing a listed item; red: unlisted/empty with an upgrade; nil: no data.
function O.BadgeFor(row)
    if not row then return nil end
    if row.badge then return row.badge end
    local top = row.top
    if not top or #top == 0 then return nil end
    for _, e in ipairs(top) do
        if e.owned == "equipped" then return e.rank == 1 and "green" or "yellow" end
    end
    return "red"
end

-- Light text for a wanted item: "TorporSim: #N for <slot>, +EP" (line 1 of the tooltip, owned by Task A).
local function lineFor(id)
    local l1
    if ns.TooltipLines then l1 = ns.TooltipLines(id) end
    if not l1 and ns.TooltipLine then l1 = ns.TooltipLine(id) end
    return l1
end
-- in the plan (or a leveling upgrade you can wear now) and not owned
local function wantedUnowned(id)
    if not id then return false end
    local wanted = (ns.Wanted and ns.Wanted(id)) or (ns.Level and ns.Level.UpgradeGain(id))
    if not wanted then return false end
    local own = ns.OwnedItems and ns.OwnedItems() or {}
    return not own[id]
end

---------------------------------------------------------------- paper doll
local badges = setmetatable({}, { __mode = "k" })
function O.RefreshBadges()
    if not _G.CharacterFrame or not _G.CreateFrame or not ns.SlotRows then return end
    local on = opt("paperdoll", true)
    local rows = on and ns.SlotRows() or {}
    local by = {}
    for _, r in ipairs(rows) do by[r.slot] = r end
    for slot, name in pairs(SLOTBTN) do
        local b = _G[name]
        if b then
            local bd = badges[b]
            local color = COLORS[O.BadgeFor(by[slot]) or ""]
            if color and not bd then
                bd = { tex = b:CreateTexture(nil, "OVERLAY"), txt = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall") }
                bd.tex:SetSize(8, 8); bd.tex:SetPoint("TOPRIGHT", b, "TOPRIGHT", -1, -1)
                bd.txt:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 2)
                badges[b] = bd
            end
            if bd then
                if color then
                    bd.tex:SetColorTexture(color[1], color[2], color[3], color[4]); bd.tex:Show()
                    local g = by[slot].gain
                    bd.txt:SetText(g and g > 0 and fmt(g) or ""); bd.txt:Show()
                else bd.tex:Hide(); bd.txt:Hide() end
            end
        end
    end
end

-- F248: enchant text at the foot of each character-frame slot (Enchants.lua): the best one for an unenchanted or worse-enchanted piece
-- (gold / orange), or the planned one not worn yet (blue). ASCII only. Off with the enchantText setting.
local ENCH_COLOR = { missing = { 1, 0.82, 0.2 }, better = { 1, 0.6, 0.2 }, planned = { 0.4, 0.8, 1 } }
local enchTexts = setmetatable({}, { __mode = "k" })
function O.RefreshEnchants()
    local E = ns.Enchants
    if not (E and _G.CharacterFrame) then return end
    local S = ns.Settings
    local on = not (S and S.Get) or S.Get("enchantText") ~= false
    local env = on and E.Env() or nil
    for _, inv in ipairs(E.ORDER) do
        local b = _G[SLOTBTN[inv] or ""]
        if b and b.CreateFontString then
            local r = on and E.SlotText(inv, env) or nil
            local fs = enchTexts[b]
            if r and not fs then
                fs = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
                fs:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 1, 2)
                enchTexts[b] = fs
            end
            if fs then
                if r then
                    local c = ENCH_COLOR[r.state] or ENCH_COLOR.missing
                    fs:SetText(r.text); fs:SetTextColor(c[1], c[2], c[3]); fs:Show()
                else fs:SetText(""); fs:Hide() end
            end
        end
    end
end

---------------------------------------------------------------- spec stat rows (F251, spec naowh-bis-small s1)
-- Only the stats the spec weighs (Level.Weights), heaviest first, each with its total now and a bar = sqrt(weight / heaviest weight).
-- Totals are secret in combat (UnitStat, ratings): a secret goes straight into FontString:SetText, never compared, formatted or
-- added; anything that needs maths shows "-". Plain totals use %.0f (a %d overflows past 2^31).
local STATROWS = { -- display order is the tie-break; idx = UnitStat index
    { key = "str", label = "Strength", idx = 1 }, { key = "agi", label = "Agility", idx = 2 }, { key = "sta", label = "Stamina", idx = 3 },
    { key = "int", label = "Intellect", idx = 4, mana = true }, { key = "spi", label = "Spirit", idx = 5, mana = true },
    { key = "hit", label = "Hit %", rate = "hit" }, { key = "crit", label = "Crit %", rate = "crit" } }
local MANALESS = { warrior = true, rogue = true }
local YARD = { { "sp", "Spell damage" }, { "healing", "Healing" }, { "str", "Strength" }, { "ap", "Attack power" }, { "agi", "Agility" },
    { "rap", "Ranged attack power" }, { "sta", "Stamina" }, { "int", "Intellect" } }
local SCHOOLS = { { "holy", 2 }, { "fire", 3 }, { "nature", 4 }, { "frost", 5 }, { "shadow", 6 }, { "arcane", 7 } } -- GetSpellCritChance school index, in a fixed order
local function secretv(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end

-- -> rows { key, label, weight, share, idx | rate, spell, ranged }, title. w = Level.Weights(), class lowercase.
function O.StatRows(w, class)
    local rows, top = {}, 0
    if type(w) ~= "table" then return rows, nil end
    -- the scale is the heaviest stat that can be shown (a row or the title); weapon dps and the like have neither
    for _, d in ipairs(STATROWS) do local v = w[d.key]; if type(v) == "number" and v > top and not (d.mana and MANALESS[class]) then top = v end end
    for _, y in ipairs(YARD) do local v = w[y[1]]; if type(v) == "number" and v > top then top = v end end
    if top <= 0 then return rows, nil end
    local spell = false
    local school, sw = nil, 0
    for _, e in ipairs(SCHOOLS) do if type(w[e[1]]) == "number" and w[e[1]] > sw then school, sw = e[2], w[e[1]] end end -- a tie keeps the lower index
    spell = (w.sp or w.healing or school) and true or false -- school damage alone (FireSpellDamage) is still a caster
    if not school and spell then school = 2 end -- no school weighed (healers, plain spell damage): holy
    local ranged = (w.rap and not spell) and true or false
    for order, d in ipairs(STATROWS) do
        local wt = w[d.key]
        if type(wt) == "number" and wt > 0 and not (d.mana and MANALESS[class]) then
            rows[#rows + 1] = { key = d.key, label = d.label, weight = wt, share = math.sqrt(wt / top), idx = d.idx, rate = d.rate,
                spell = spell, ranged = ranged, school = school, order = order }
        end
    end
    table.sort(rows, function(a, b) if a.weight ~= b.weight then return a.weight > b.weight end return a.order < b.order end)
    local title
    for _, y in ipairs(YARD) do if w[y[1]] == 1 then title = y[2]; break end end -- the weight-1 "yardstick" stat
    if not title and rows[1] then title = rows[1].label end
    title = title and L[title]
    return rows, title
end

local function call(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b = pcall(f, ...)
    if ok then return a, b end
end
-- the total of one row, raw: a number, a secret (only for SetText), or nil
local function rawTotal(r)
    if r.idx then
        local _, eff = call(_G.UnitStat, "player", r.idx)
        return eff
    end
    if r.rate == "hit" then
        local rating = call(_G.GetCombatRatingBonus, r.spell and 8 or (r.ranged and 7 or 6))
        local modf = _G.GetHitModifier -- the reader of this kind only: a missing one is a dash, never another kind's number
        if r.spell then modf = _G.GetSpellHitModifier elseif r.ranged then modf = _G.GetRangedHitModifier end
        if type(modf) ~= "function" then return nil end
        local mod = call(modf)
        if secretv(mod) then return nil end                       -- an addition we cannot do
        if secretv(rating) then
            if mod == nil or mod == 0 then return rating end      -- nothing to add: the secret is the total
            return nil
        end
        if type(rating) ~= "number" then return nil end
        return rating + (tonumber(mod) or 0)
    end
    if r.rate == "crit" then
        if r.spell then return (call(_G.GetSpellCritChance, r.school or 2)) end
        if r.ranged then return (call(_G.GetRangedCritChance)) end
        return (call(_G.GetCritChance))
    end
end
local function plain(r, v)
    if type(v) ~= "number" then return nil end
    return string.format(r.rate and "%.1f" or "%.0f", v + 1e-9) -- +1e-9: 10.25 rounds up, not to even
end
-- plain text of a total ("-" when unreadable or secret): for John tools and anything that needs maths
function O.StatText(r)
    local v = rawTotal(r)
    if secretv(v) then return "-" end
    return plain(r, v) or "-"
end
-- paint a total into a FontString: a secret is handed straight to SetText
function O.SetStatText(fs, r)
    local v = rawTotal(r)
    if secretv(v) then fs:SetText(v) else fs:SetText(plain(r, v) or "-") end
end

-- spirit hover: health (and mana, for classes with mana) regained per 5 s standing; "-" when the game gives nothing plain
function O.SpiritCard(class)
    local function per5(f, unitF, mult)
        local v = call(f)
        if secretv(v) then return "-" end
        if type(v) ~= "number" then v = call(unitF, "player") end -- the Classic unit-style names
        if secretv(v) or type(v) ~= "number" then return "-" end
        return string.format("%.0f", v * mult)
    end
    return { health5 = per5(_G.GetHealthRegenFromSpirit, _G.GetUnitHealthRegenRateFromSpirit, 0.75 * 5), mana5 = (not MANALESS[class]) and per5(_G.GetManaRegenFromSpirit, _G.GetUnitManaRegenRateFromSpirit, 5) or nil }
end
local HINTS = { str = "Attack power; block value for warriors, paladins and shamans only.",
    agi = "Crit, dodge and armor; attack power for rogues, hunters and druids; ranged attack power only for warriors.",
    sta = "Health.", int = "Mana and spell crit.", spi = "Health and mana regeneration.",
    hit = "Chance to hit, up to the cap.", crit = "Chance to crit." }

local function levelOf() local LV = ns.Level; return LV and LV.Weights and LV.Weights(), LV and LV.PlayerClass and LV.PlayerClass() or "" end
local function statBlock(f)
    local w, class = levelOf()
    local rows, title = O.StatRows(w, class)
    f.statTitle = f.statTitle or f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.statTitle:ClearAllPoints(); f.statTitle:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -412)
    f.statTitle:SetText(title and (L["Stats this spec weighs"] .. " - " .. title) or ""); f.statTitle:Show()
    f.stats = f.stats or {}
    for i = 1, math.max(#rows, #f.stats) do
        local r, row = rows[i], f.stats[i]
        if r and not row then
            row = _G.CreateFrame("Frame", nil, f)
            row:SetSize(270, 16); row:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -428 - (i - 1) * 18)
            row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
            row.val = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); row.val:SetPoint("LEFT", row, "LEFT", 90, 0)
            row.bar = row:CreateTexture(nil, "ARTWORK"); row.bar:SetHeight(6); row.bar:SetPoint("LEFT", row, "LEFT", 150, 0)
            row:EnableMouse(true)
            row:SetScript("OnEnter", Guard("Overlay.StatTip", function(self)
                local GT = _G.GameTooltip
                if not (GT and GT.SetOwner and self.r) then return end
                GT:SetOwner(self, "ANCHOR_RIGHT"); GT:SetText(L[self.r.label])
                GT:AddLine(L[HINTS[self.r.key] or ""], 1, 1, 1, true)
                if self.r.key == "spi" then
                    local _, cls = levelOf()
                    local c = O.SpiritCard(cls)
                    GT:AddLine(string.format(L["Health per 5 s: %s"], c.health5), 1, 1, 1)
                    if c.mana5 then GT:AddLine(string.format(L["Mana per 5 s: %s"], c.mana5), 1, 1, 1) end
                end
                GT:Show()
            end))
            row:SetScript("OnLeave", function() if _G.GameTooltip and _G.GameTooltip.Hide then _G.GameTooltip:Hide() end end)
            f.stats[i] = row
        end
        if r then
            row.r = r
            row.name:SetText(L[r.label]); O.SetStatText(row.val, r)
            row.bar:SetColorTexture(1, 0.82, 0, 1); row.bar:SetWidth(math.max(2, math.floor(110 * r.share))); row:Show()
        elseif row then row:Hide() end
    end
    f:SetHeight(428 + #rows * 18 + 10)
    return rows
end

---------------------------------------------------------------- side panel
local panel
local function panelVisible() return panel and (panel.IsVisible and panel:IsVisible() or (not panel.IsVisible and panel:IsShown())) and true or false end
local function panelRefresh()
    if not panel then return end
    local okR, rows = pcall(function() return ns.SlotRows and ns.SlotRows() or {} end)
    if not okR then rows = {} end
    for i, line in ipairs(panel.lines) do
        local r = rows[i]
        if r then
            local g = r.gain and r.gain > 0 and (" " .. fmt(r.gain) .. " EP") or ""
            line.slot = r.slot
            line.text:SetText((r.slotName or "") .. g)
            line:Show()
        else line:Hide() end
    end
    local ok, err = pcall(statBlock, panel) -- the stat rows never take the slot list down with them
    if not ok and ns.Diagnostics and ns.Diagnostics.Record then pcall(ns.Diagnostics.Record, "Overlay stat rows: " .. tostring(err), nil, { module = "Overlay" }) end
end
function O.TogglePanel()
    if not _G.CharacterFrame or not _G.CreateFrame then return end
    if not panel then
        local f = _G.CreateFrame("Frame", "TorporSimSidePanel", _G.CharacterFrame, "BasicFrameTemplateWithInset")
        f:SetSize(300, 440); f:SetPoint("TOPLEFT", _G.CharacterFrame, "TOPRIGHT", -32, 0)
        f.lines = {}
        f:SetScript("OnShow", Guard("Overlay.PanelShow", function() panelRefresh() end)) -- totals move while the sheet is closed
        for i = 1, 17 do
            local b = _G.CreateFrame("Button", nil, f)
            b:SetSize(270, 20); b:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30 - (i - 1) * 22)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.text:SetPoint("LEFT", b, "LEFT", 0, 0)
            b:SetScript("OnClick", function(self)
                local UI = ns.UI or (_G.TorporSim and _G.TorporSim.UI)
                if UI and UI.Open then UI.Open("gear"); if ns.Panels and ns.Panels.Focus then ns.Panels.Focus(self.slot) end end
            end)
            f.lines[i] = b
        end
        panel = f
        f:Hide()
    end
    if panel:IsShown() then panel:Hide() else panelRefresh(); panel:Show() end
end
-- show or hide the side panel (John's gear.stat_panel); -> whether it is shown now
function O.SetPanel(show)
    if not _G.CharacterFrame or not _G.CreateFrame then return false end
    if not panel then O.TogglePanel(); if not show then panel:Hide() end -- the first call builds it, shown
    elseif show and not panel:IsShown() then panelRefresh(); panel:Show()
    elseif not show then panel:Hide() end
    return panelVisible()
end

---------------------------------------------------------------- loot / roll / bags
local borders = setmetatable({}, { __mode = "k" })
local function border(btn)
    local b = borders[btn]
    if b then return b end
    b = { label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall") }
    b.label:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -2, -2)
    for i, a in ipairs({ "TOPLEFT", "BOTTOMLEFT", "TOPLEFT", "TOPRIGHT" }) do
        local t = btn:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(0, 1, 0, 1)
        if i <= 2 then t:SetPoint(a, btn, a, 0, 0); t:SetPoint(i == 1 and "TOPRIGHT" or "BOTTOMRIGHT", btn, i == 1 and "TOPRIGHT" or "BOTTOMRIGHT", 0, 0); t:SetHeight(2)
        else t:SetPoint(a, btn, a, 0, 0); t:SetPoint(i == 3 and "BOTTOMLEFT" or "BOTTOMRIGHT", btn, i == 3 and "BOTTOMLEFT" or "BOTTOMRIGHT", 0, 0); t:SetWidth(2) end
        b[i] = t
    end
    borders[btn] = b
    return b
end
local function setBorder(btn, on, text)
    local b = on and border(btn) or borders[btn]
    if not b then return end
    for i = 1, 4 do if on then b[i]:Show() else b[i]:Hide() end end
    b.label:SetText(on and text or "")
end

function O.RefreshLoot()
    if not _G.GetLootSlotLink then return end
    for i = 1, 4 do
        local btn = _G["LootButton" .. i]
        if btn then
            local slot = btn.slot
            local id = slot and idOf(pc(_G.GetLootSlotLink, slot))
            local on = wantedUnowned(id)
            local w = on and ns.Wanted and ns.Wanted(id)
            setBorder(btn, on, w and ("#" .. w.rank) or (on and "+" or ""))
        end
    end
end
function O.ClearLoot() for btn in pairs(borders) do setBorder(btn, false) end end

local rollText = setmetatable({}, { __mode = "k" })
function O.RefreshRoll(frame)
    if not frame or not _G.GetLootRollItemLink then return end
    -- John's badge (Rolls.lua) says it all, plan rank included: no second line then
    local john = ns.Rolls and pc(ns.Rolls.Paint, frame)
    if john then if rollText[frame] then rollText[frame]:SetText("") end return end
    local id = idOf(pc(_G.GetLootRollItemLink, frame.rollID))
    local fs = rollText[frame]
    if not fs then
        if not id then return end
        fs = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 2)
        rollText[frame] = fs
    end
    fs:SetText(id and ns.Wanted and ns.Wanted(id) and lineFor(id) or "")
end

-- F247 bag marks: plan rank "#N" or the upgrade's % of your gear (green), off-spec-only upgrades in a second colour (blue),
-- and a sword icon on pieces of any saved gear set (off-spec and backup sets too; Sell keeps those).
local MAIN, OFF = { 0.2, 1, 0.2, 0.25 }, { 0.3, 0.8, 1, 0.3 }
O.SET_ICON = "Interface\\Icons\\INV_Sword_04"
O.BagEnv = {
    wanted = function(id) return ns.Wanted and ns.Wanted(id) end,
    delta = function(id) return ns.Delta and ns.Delta(id) end,
    gain = function(id) return ns.Level and ns.Level.UpgradeGain(id) end,
    pct = function(g) return ns.Level and ns.Level.GearPct and ns.Level.GearPct(g) end,
    off = function(link, id) if ns.Level and ns.Level.PlanTarget() then return nil end -- the main mark's wear rule (UpgradeGain): wearable now, at your level
        local R, LV = ns.Rolls, ns.Level
        local rec = LV and LV.DB()[id]
        if not (rec and R and R.OffSpec and rec.lvl <= LV.PlayerLevel() and LV.Legal(rec, LV.PlayerClass(), LV.PlayerLevel())) then return nil end
        return R.OffSpec(link, id, LV.SpecName())
    end,
    setOf = function(id) return ns.GearSets and ns.GearSets.SetOf(id) end,
}
local function pctText(p) return string.format(p >= 10 and "%+.0f%%" or "%+.1f%%", p) end
-- -> { text = "#2" | "+3.2%" | "+", off = true | nil, tint = {r, g, b, a} | nil, set = name | nil } | nil (nothing to mark)
function O.BagMark(id, link, e)
    if not id then return nil end
    e = e or O.BagEnv
    local m = { set = pc(e.setOf, id) }
    local w = pc(e.wanted, id)
    local d = w and pc(e.delta, id)
    local g = not (type(d) == "number" and d > 0) and tonumber((pc(e.gain, id))) or nil
    if type(d) == "number" and d > 0 then m.text = "#" .. tostring(w.rank or "?")
    elseif g and g > 0 then local p = tonumber((pc(e.pct, g))); m.text = p and pctText(p) or "+"
    else
        local o = pc(e.off, link, id)
        local p = type(o) == "table" and tonumber(o.pct)
        if p and p >= (ns.Level and ns.Level.MIN_PCT or 0.5) then m.text, m.off = pctText(p), true end
    end
    if m.text then m.tint = m.off and OFF or MAIN end
    if m.text or m.set then return m end
end

local bagMarks = setmetatable({}, { __mode = "k" })
local function paintBag(btn, m)
    local t = bagMarks[btn]
    if not m then if t then t.tint:Hide(); t.text:Hide(); t.set:Hide() end return end
    if not t then
        t = { tint = btn:CreateTexture(nil, "OVERLAY"), text = btn:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"), set = btn:CreateTexture(nil, "OVERLAY") }
        t.tint:SetAllPoints(btn)
        t.text:SetPoint("TOP", btn, "TOP", 0, -2)
        t.set:SetSize(12, 12); t.set:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 2, 2); t.set:SetTexture(O.SET_ICON)
        bagMarks[btn] = t
    end
    local c = m.tint
    if c then t.tint:SetColorTexture(c[1], c[2], c[3], c[4]); t.tint:Show(); t.text:SetText(m.text); t.text:SetTextColor(c[1], c[2], c[3]); t.text:Show()
    else t.tint:Hide(); t.text:Hide() end
    if m.set then t.set:Show() else t.set:Hide() end
end
O.PaintBag = paintBag -- F323: the same marks on TorporSim's bag window buttons
function O.RefreshBags(frame)
    if not opt("bags", false) or not frame then return end
    local C = _G.C_Container
    local getlink = (C and C.GetContainerItemLink) or _G.GetContainerItemLink
    if not getlink then return end
    local name = pc(frame.GetName, frame)
    local bag = pc(frame.GetID, frame)
    for i = 1, tonumber(frame.size) or 0 do
        local btn = name and _G[name .. "Item" .. i]
        if btn then
            local link = pc(getlink, bag, pc(btn.GetID, btn))
            paintBag(btn, O.BagMark(idOf(link), link))
        end
    end
end

-- John tools (F300): read-only; the marks are the same with the bag overlay option off
local function bagMarksNow()
    local C = _G.C_Container
    local slots, getlink = C and C.GetContainerNumSlots, C and C.GetContainerItemLink
    local out, n = {}, 0
    if not (slots and getlink) then return { n = 0, items = out } end
    for bag = 0, tonumber(_G.NUM_BAG_SLOTS) or 4 do
        for s = 1, tonumber((pc(slots, bag))) or 0 do
            local link = pc(getlink, bag, s)
            local m = O.BagMark(idOf(link), link)
            if m then
                n = n + 1
                if #out < 3 then out[#out + 1] = { i = idOf(link), t = m.text, off = m.off, set = m.set and m.set:sub(1, 24) } end
            end
        end
    end
    return { n = n, items = out }
end
local gearOpts, liveEnv -- defined with the arrival code below
function O.RegisterTools()
    local T = ns.Tools
    if not (T and T.Register) then return end
    T.Register("bags.marks", { kind = "read", desc = "Bag items TorporSim marks: plan rank, upgrade %, off-spec upgrade, gear-set piece (first 3)",
        returns = "{ n, items = { { i = item, t = '#2' | '+3.2%', off, set } } }", run = bagMarksNow })
    T.Register("gear.stat_rows", { kind = "read", desc = "The stats this spec weighs, heaviest first, with your total now ('-' when the game keeps it secret or it is unreadable)",
        returns = "{ n = rows in all, rows = { 'hit 8.0', 'int 1234', ... } as many as fit the strip, unavailable = true when a total shows '-' }",
        run = function()
            local w, class = levelOf()
            local rows = O.StatRows(w, class)
            local out, na = {}, false
            local J = ns.Json
            for i, r in ipairs(rows) do
                local t = O.StatText(r)
                if t == "-" then na = true end
                out[i] = r.key .. " " .. t
                if J and J.encode and #J.encode({ n = #rows, rows = out, unavailable = na or nil }) > T.RESULT_MAX - 4 then out[i] = nil; break end
                if not J and i >= 3 then break end
            end
            return { n = #rows, rows = out, unavailable = na or nil }
        end })
    T.Register("gear.stat_panel", { kind = "action", desc = "Show or hide TorporSim's side panel on the character sheet (slot upgrades and the spec stat rows)",
        args = { show = { type = "boolean", req = true } }, returns = "{ shown }",
        run = function(a) return { shown = O.SetPanel(a.show) } end })
    T.Register("gear.set_of", { kind = "read", desc = "Which saved gear set holds an item (such pieces are never sold)",
        args = { item = { type = "id", req = true } }, returns = "{ item, set | nil }",
        run = function(a) return { item = a.item, set = ns.GearSets and ns.GearSets.SetOf(a.item) or nil } end })
    T.Register("shop.marks", { kind = "read", desc = "The open merchant's items TorporSim marks as upgrades (first 3), whether the marks are on, and the Blizzard AH cell hook",
        returns = "{ on, n, items = { { i = item, t = '#2' | '+3.2%', off } }, ah = 'ok' | 'absent' | nil }",
        run = function()
            local out, n = {}, 0
            local num, getid = _G.GetMerchantNumItems, _G.GetMerchantItemID
            for idx = 1, math.min(tonumber((pc(num or function() end))) or 0, 200) do
                local id = tonumber((pc(getid or function() end, idx)))
                local m = O.ShopMark(id)
                if m then n = n + 1; if #out < 3 then out[#out + 1] = { i = id, t = m.text, off = m.off } end end
            end
            return { on = shopOn(), n = n, items = out, ah = O.ahHook }
        end })
    T.Register("gear.arrivals", { kind = "read", desc = "Upgrades that just arrived in the bags (ids and counts only) and whether auto put-on is on",
        returns = "{ n, auto, items = { { i = item, bag, slot } } (first 3) }",
        run = function()
            local out = {}
            for i, a in ipairs(O.arrivals) do if i <= 3 then out[#out + 1] = { i = a.id, bag = a.bag, slot = a.slot } end end
            return { n = #O.arrivals, auto = gearOpts().autoEquip == true, items = out }
        end })
    T.Register("gear.put_on", { kind = "prepare", desc = "Prepare a Put on button for the newest arrived upgrade; the player clicks it, never run in combat",
        returns = "{ prepared = label }",
        run = function()
            local a = O.arrivals[#O.arrivals]
            if not a then return nil, "no arrival" end
            return { label = L["Put on"], click = function() local env = liveEnv(); if O.Recheck(a, env) then O.PutOn(a, env) end end }
        end })
    T.Register("shop.mark", { kind = "read", desc = "TorporSim's upgrade mark for an item seen at a merchant or the auction house",
        args = { item = { type = "id", req = true } }, returns = "{ item, t = '#2' | '+3.2%' | nil, off }",
        run = function(a) local m = O.ShopMark(a.item); return { item = a.item, t = m and m.text, off = m and m.off } end })
    T.Register("quest.custom", { kind = "read", desc = "Whether the guild's quest data lacks a quest id (custom = true). Not proof of Forever custom content: the data leaves out some stock quests; nothing is claimed without the data",
        args = { quest = { type = "id", req = true } }, returns = "{ quest, custom }",
        run = function(a) return { quest = a.quest, custom = O.QuestKind(a.quest) == "custom" } end })
    T.Register("quest.badge", { kind = "action", desc = "Turn the 'Not in guild data' badge and purple tint on the quest frames on or off",
        args = { on = { type = "boolean", req = true } }, returns = "on",
        run = function(a)
            local d = _G.TorporSimDB
            if type(d) ~= "table" then return false end
            d.ui = type(d.ui) == "table" and d.ui or {}
            d.ui.questBadge = (a.on == true or a.on == "true") and true or false
            pcall(O.RefreshQuestBadge, false); pcall(O.RefreshQuestBadge, true)
            return d.ui.questBadge
        end })
end

---------------------------------------------------------------- recipes: already known / the guild needs it (F059)
-- o = {recipeOf(item) -> data recipe {s, i, ri, n} | nil, known(rec) -> "" (me) | alt name | nil, guildNeed(item made) -> open order qty}
-- -> {known, guild, rec} | nil (not a recipe item, or nothing to say)
function O.RecipeState(id, o)
    local rec = id and o.recipeOf(id)
    if not rec then return nil end
    local known = o.known(rec)
    local guild = rec.i and o.guildNeed(rec.i) or 0
    if known == nil and guild <= 0 then return nil end
    return { known = known, guild = guild > 0 and guild or nil, rec = rec }
end
-- red: already known on this account (do not buy it twice); green: guild orders want what it makes
function O.RecipeTint(s)
    if not s then return nil end
    if s.known then return { 1, 0.25, 0.25, 0.35 } end
    return { 0.25, 1, 0.25, 0.35 }
end
function O.RecipeLine(s)
    if not s then return nil end
    local t = {}
    if s.known == "" then t[1] = L["you know it"] elseif s.known then t[1] = string.format(L["%s knows it"], s.known) end
    if s.guild then t[#t + 1] = string.format(L["guild orders want %.0f"], s.guild) end
    return L["Recipe:"] .. " " .. table.concat(t, "; ")
end
-- the client side: Crafts data by recipe item, Crafts.Known (this account's characters), the synced guild orders
local riIndex, riOf
local function recipeOf(id)
    local CB = ns.Crafts
    local data = CB and CB.Data and CB.Data()
    if not data then return nil end
    if riOf ~= data then
        riIndex, riOf = {}, data
        for pname, pd in pairs(data.profs or {}) do
            for _, r in ipairs(pd.recipes or {}) do if r.ri then riIndex[r.ri] = { rec = r, prof = pname } end end
        end
    end
    local e = riIndex[tonumber(id)]
    if e then e.rec.prof = e.rec.prof or e.prof; return e.rec end
end
local function knownOf(rec)
    local CB = ns.Crafts
    if not (CB and CB.Known and CB.WhoKnows) then return nil end
    local ok, t = pcall(CB.Known)
    return ok and type(t) == "table" and CB.WhoKnows(t[rec.prof], rec) or nil
end
local function guildNeed(item)
    local Or = ns.Orders
    local ok, rows = pcall(Or and Or.Synced or error)
    local n = 0
    for _, r in ipairs(ok and type(rows) == "table" and rows or {}) do
        if r.i == item and r.st ~= "cancelled" and r.st ~= "done" then n = n + (r.r or 0) end
    end
    return n
end
O.RecipeEnv = { recipeOf = recipeOf, known = knownOf, guildNeed = guildNeed }
function O.RecipeStateFor(id) if opt("recipeTint", true) then return O.RecipeState(id, O.RecipeEnv) end end
-- the merchant's recipe items: a tint over the icon (post-hook of the page update; Blizzard's own colours stay under it)
local tints = setmetatable({}, { __mode = "k" })
local hooked = {} -- Install's hooks, once each
function O.RefreshMerchant()
    local buyback = _G.MerchantFrame and _G.MerchantFrame.selectedTab and _G.MerchantFrame.selectedTab ~= 1
    local per = tonumber(_G.MERCHANT_ITEMS_PER_PAGE) or 10
    local page = _G.MerchantFrame and tonumber(_G.MerchantFrame.page) or 1
    for i = 1, per do
        local btn = _G["MerchantItem" .. i .. "ItemButton"]
        if btn then
            local idx = (page - 1) * per + i
            local id = tonumber((pc(_G.GetMerchantItemID or function() end, idx))) or idOf(pc(_G.GetMerchantItemLink or function() end, idx))
            local c = not buyback and O.RecipeTint(id and O.RecipeStateFor(id))
            paintBag(btn, not buyback and O.ShopMark(id) or nil) -- F242
            local t = tints[btn]
            if c then
                if not t then t = btn:CreateTexture(nil, "OVERLAY"); t:SetAllPoints(btn); tints[btn] = t end
                t:SetColorTexture(c[1], c[2], c[3], c[4]); t:Show()
            elseif t then t:Hide() end
        end
    end
end

---------------------------------------------------------------- F242 upgrade marks on merchant and AH rows
-- the bag mark's upgrade part ("#N" / "+x%", off-spec flag); no gear-set icon: a shop item is not yours yet. Auction rows give
-- only an id: weighed without a random suffix.
function O.ShopMark(id)
    if not id or not shopOn() then return nil end
    local m = O.BagMark(id, "item:" .. id)
    if m and m.text then return { text = m.text, off = m.off, tint = m.tint } end
end
-- our Market browse rows (the AH replacement): "+3.2% " before the name, in the mark's colour (a long name is cut, never the mark)
function O.ShopPrefix(id)
    local m = O.ShopMark(id)
    if not m then return "" end
    local c = m.tint
    return string.format("|cff%02x%02x%02x%s|r ", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255), m.text)
end
-- Blizzard's AH item cells (when the player uses Blizzard's AH): post-hook of the cell mixin. Forever's name is a probe: the
-- result ("ok" | "absent") goes to shop.marks. Cells made before the hook are marked only after a reload (accepted).
function O.InstallAH()
    if hooked.ah then return "ok" end
    local mx = _G.AuctionHouseTableCellItemDisplayMixin
    if not (_G.hooksecurefunc and type(mx) == "table" and type(mx.Populate) == "function") then O.ahHook = "absent"; return "absent" end
    hooked.ah, O.ahHook = true, "ok"
    _G.hooksecurefunc(mx, "Populate", Guard("Overlay.AHCell", function(cell, row)
        local key = type(row) == "table" and row.itemKey
        paintBag(cell, O.ShopMark(type(key) == "table" and tonumber(key.itemID) or nil))
    end))
    return "ok"
end
function O.RefreshShops()
    O.RefreshMerchant()
    local pg = ns.Market and ns.Market.page -- Market.lua browse list: redraw the visible rows
    if pg and pg.Render then pcall(pg.Render) end
end

---------------------------------------------------------------- upgrade notice
local prev, notified = nil, {}
-- Scan bags (not equipped) for listed items that are an upgrade; notice once per item id. prime: no notice.
function O.Scan(prime)
    if not (ns.OwnedItems and ns.Wanted) then return end
    local own, cur = ns.OwnedItems(), {}
    for id in pairs(own) do cur[id] = true end
    if prev and not prime then
        for id in pairs(cur) do
            if not prev[id] and not notified[id] then
                local w = ns.Wanted(id)
                local gain, _, flag
                if w and ns.Delta then gain, _, flag = ns.Delta(id) end
                -- unlisted equipped item: gain unknown, show the absolute EP (never invent a delta)
                if w and (not ns.Delta or (gain and gain > 0) or flag == "unlisted") then
                    notified[id] = true
                    local link = select(2, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo or function() end, id)) or ("item:" .. id)
                    print(string.format(L["TorporSim: %s is #%d for %s, %s EP - equip it"], link, w.rank,
                        ns.SlotName and ns.SlotName(w.slot) or tostring(w.slot), fmt(gain or w.ep or 0)))
                end
            end
        end
    end
    prev = cur
end

---------------------------------------------------------------- F399: arrival notice + opt-in auto put-on
-- One chat line "<link> +x% <slot> [Put on]" when a wearable main-spec upgrade lands in the bags from outside (loot, buy, mail,
-- trade; not a bag move, not an item just taken off). [Put on] is our own chat link: the player's click is the one equip.
-- Auto put-on (TorporSimDB.gear.opts.autoEquip, off by default) waits out combat, skips bind-on-equip, goal-reserved and
-- queued-craft items, gear-set pieces and the off-spec outfit; one EquipItemByName per trigger. Session tables only.
-- ponytail: the upgrade goal (F397) is on another branch: ns.Goal.Reserved(id) is the seam, absent = nothing reserved.
function gearOpts()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.gear) ~= "table" then d.gear = {} end
    if type(d.gear.opts) ~= "table" then d.gear.opts = {} end
    return d.gear.opts
end
local seenLinks, pending, removedAt, ARRIVAL_MAX = {}, nil, {}, 40
local function nowT() return tonumber((pc(_G.GetTime))) or os.time() end

-- prev = { [id] = count }, cur = { { id, link, bag, slot } }, env = { gain(id), removed(id), seen = {} } -> arrivals (new ids or more of one)
function O.ArrivalDiff(prev, cur, env)
    local count, out = {}, {}
    for _, e in ipairs(cur) do count[e.id] = (count[e.id] or 0) + 1 end
    for _, e in ipairs(cur) do
        if #out >= (env.max or 3) then break end
        if (count[e.id] or 0) > (prev[e.id] or 0) and not env.removed(e.id) and not env.seen[e.link] then
            local g, inv = env.gain(e.id)
            if g then
                env.seen[e.link] = true
                out[#out + 1] = { id = e.id, link = e.link, bag = e.bag, slot = e.slot, gain = g, inv = inv }
                count[e.id] = prev[e.id] or 0 -- one line per count step, not per copy
            end
        end
    end
    return out
end

-- env = { autoEquip, combat, boe(a), reserved(id), queued(id), offOn, inSet(id) } -> the one arrival to put on, or nil
function O.AutoPick(list, env)
    if env.autoEquip ~= true or env.combat or env.offOn then return nil end
    for _, a in ipairs(list) do
        if not (env.boe(a) or env.reserved(a.id) or env.queued(a.id) or env.inSet(a.id)) then return a end
    end
end

-- one EquipItemByName, never in combat -> "now" | "combat"
function O.PutOn(a, env)
    if env.combat then return "combat" end
    env.equip(a.link, a.inv)
    return "now"
end
-- still worth wearing at the moment of the click / combat end: an upgrade and not already on
function O.Recheck(a, env)
    if not env.gain(a.id) then return false end
    return not env.worn(a)
end
-- no arrival lines for a few seconds after login: the bags load in a burst
function O.Quiet(loginAt, now) return loginAt ~= nil and now - loginAt < 5 end
function O.Queue(a) pending = a end
-- PLAYER_REGEN_ENABLED: the waiting pick goes on once -> true when it did
function O.Flush(env)
    if not pending or env.combat then return false end
    local a = pending; pending = nil
    O.PutOn(a, env)
    return true
end
function O.ParseEquipLink(s)
    local b, sl = tostring(s):match("^tsim:equip:(%d+):(%d+)$")
    if b then return tonumber(b), tonumber(sl) end
end

function liveEnv()
    local G, Q = ns.GearSets, ns.Queue
    local ce = _G.C_Item
    return {
        combat = _G.InCombatLockdown and _G.InCombatLockdown() and true or false,
        equip = function(link, inv) if ce and ce.EquipItemByName then pcall(ce.EquipItemByName, link, inv) elseif _G.EquipItemByName then pcall(_G.EquipItemByName, link, inv) end end,
        autoEquip = gearOpts().autoEquip,
        gain = function(id) if ns.Level and ns.Level.UpgradeGain then return pc(ns.Level.UpgradeGain, id) end end,
        removed = function(id) local t = removedAt[id]; return t and nowT() - t <= 2 end,
        seen = seenLinks,
        worn = function(a) for slot = 1, 19 do if idOf(pc(_G.GetInventoryItemLink, "player", slot)) == a.id then return true end end return false end,
        boe = function(a) -- bind-on-equip and not yet bound: the game would ask to confirm
            local r = { pcall((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, a.id) } -- pc keeps only 7 values; bindType is the 14th (after the pcall flag: 15th)
            local bt = r[1] and NS(r[15]) or nil
            if bt ~= 2 then return false end
            local loc = _G.ItemLocation and _G.ItemLocation.CreateFromBagAndSlot and _G.ItemLocation:CreateFromBagAndSlot(a.bag, a.slot)
            local bound = loc and _G.C_Item and _G.C_Item.IsBound and pc(_G.C_Item.IsBound, loc)
            return not bound
        end,
        reserved = function(id) local g = ns.Goal; return g and g.Reserved and g.Reserved(id) and true or false end,
        queued = function(id) -- an item a queued craft makes or consumes
            for _, l in ipairs(Q and Q.Items and Q.Items() or {}) do if l.item == id or l.itemId == id then return true end end
            return false
        end,
        offOn = (function() -- every piece of the off-spec outfit is worn
            local cfg = G and G.Cfg and G.Cfg().outfit
            if not (cfg and cfg.off) then return false end
            for _, s in ipairs(G.All()) do
                if s.name == cfg.off then
                    local any = false
                    for slot, id in pairs(s.items or {}) do any = true; if idOf(pc(_G.GetInventoryItemLink, "player", slot)) ~= id then return false end end
                    return any
                end
            end
            return false
        end)(),
        inSet = function(id) return G and G.SetOf and G.SetOf(id) and true or false end,
    }
end

local function bagEntries()
    local out, C = {}, _G.C_Container
    local nb = (C and C.GetContainerNumSlots) or _G.GetContainerNumSlots
    local gl = (C and C.GetContainerItemLink) or _G.GetContainerItemLink
    if not (nb and gl) then return nil end
    for bag = 0, (tonumber(_G.NUM_BAG_SLOTS) or 4) do
        for slot = 1, tonumber((pc(nb, bag))) or 0 do
            local link = pc(gl, bag, slot)
            local id = idOf(link)
            if id then out[#out + 1] = { id = id, link = link, bag = bag, slot = slot } end
        end
    end
    return out
end
local bagPrev, wornPrev, loginAt = nil, nil, nil
-- what was taken off (its id, for 2 s) so putting it back in a bag is no arrival
function O.NoteWorn()
    local cur = {}
    for slot = 1, 19 do cur[slot] = idOf(pc(_G.GetInventoryItemLink, "player", slot)) end
    if wornPrev then
        for slot, id in pairs(wornPrev) do if cur[slot] ~= id then removedAt[id] = nowT() end end
    end
    wornPrev = cur
end
local function countOf(list) local c = {}; for _, e in ipairs(list) do c[e.id] = (c[e.id] or 0) + 1 end return c end

O.arrivals = {} -- the last few, for the John read tool (ids only)
function O.ArrivalScan()
    local cur = bagEntries()
    if not cur then return end
    local prev = bagPrev; bagPrev = countOf(cur)
    if not prev or O.Quiet(loginAt, nowT()) then return end
    local env = liveEnv()
    local list = O.ArrivalDiff(prev, cur, env)
    for _, a in ipairs(list) do
        if gearOpts().arrivalChat ~= false then -- the chat line is its own switch; auto put-on does not depend on it
            local pct = ns.Level and ns.Level.GearPct and pc(ns.Level.GearPct, a.gain)
            local slotN = ns.Level and ns.Level.SlotName and a.inv and ns.Level.SlotName(a.inv) or ""
            print(string.format("TorporSim: %s %s %s |cff40a0ff|Htsim:equip:%d:%d|h[%s]|h|r", a.link, pct and pctText(pct) or fmt(a.gain), slotN,
                a.bag, a.slot, L["Put on"]))
        end
        O.arrivals[#O.arrivals + 1] = a
        while #O.arrivals > 3 do table.remove(O.arrivals, 1) end
    end
    -- ponytail: when combat holds the pick, OnRegen re-checks every filter with the live state
    local pick = O.AutoPick(list, env)
    if pick then
        if env.combat then O.Queue(pick) else O.PutOn(pick, env) end
    elseif env.autoEquip == true and env.combat and #list > 0 then
        for _, a in ipairs(list) do if not (env.boe(a) or env.reserved(a.id) or env.queued(a.id) or env.inSet(a.id)) and not env.offOn then O.Queue(a); break end end
    end
end
function O.OnRegen()
    if not pending then return end
    local env = liveEnv()
    local a = pending
    if env.combat then return end
    if env.autoEquip ~= true or env.offOn or env.boe(a) or env.reserved(a.id) or env.queued(a.id) or env.inSet(a.id) then pending = nil; return end
    if not O.Recheck(a, env) then pending = nil; return end
    O.Flush(env)
end
-- the chat link click (hardware): puts on what the link names if it is still that item
function O.EquipLink(link)
    local b, s = O.ParseEquipLink(link)
    if not b then return false end
    for _, a in ipairs(O.arrivals) do
        if a.bag == b and a.slot == s then
            local C = _G.C_Container
            local now = pc((C and C.GetContainerItemLink) or _G.GetContainerItemLink, b, s)
            local env = liveEnv()
            if idOf(now) == a.id and O.Recheck(a, env) then O.PutOn(a, env); return true end
        end
    end
    return false
end
if _G.hooksecurefunc and _G.SetItemRef then
    _G.hooksecurefunc("SetItemRef", function(link) if type(link) == "string" and link:find("^tsim:equip:") then Guard("Overlay.EquipLink", O.EquipLink)(link) end end)
end

---------------------------------------------------------------- quest reward picker (marks a choice; never selects one)
local function inCombat() return _G.InCombatLockdown and _G.InCombatLockdown() end
local function sellPrice(id)
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if not info then return nil end
    local r = { pcall(info, id) } -- sellPrice is GetItemInfo's 11th value
    return r[1] and tonumber(NS(r[12])) or nil
end

-- one reward's verdict: rank, value, gear % | nil. Ranks: 5 plan item (highest EP gain), 4 upgrade you can wear now (Level.lua score:
-- plan Pawn weights, class/armor rules), 3 upgrade that waits on a level, 2 upgrade for your off-spec (Rolls.lua gear sets), 1 vendor price.
local function verdict(it)
    local id = it.id
    local LV = ns.Level
    local d = id and ns.Wanted and ns.Wanted(id) and ns.Delta and ns.Delta(id)
    if type(d) == "number" and d > 0 then return 5, d end
    local g = id and LV and LV.UpgradeGain and LV.UpgradeGain(id)
    if g then return 4, g, LV.GearPct and LV.GearPct(g) or nil end
    local w = id and LV and LV.WaitGain and LV.WaitGain(id)
    if w then return 3, w, LV.GearPct and LV.GearPct(w) or nil end
    local R = ns.Rolls
    local off = id and it.link and R and R.OffSpec and LV and LV.DB and LV.Legal and pc(R.OffSpec, it.link, id, LV.SpecName and LV.SpecName())
    local rec = off and LV.DB()[id]
    if off and rec and rec.lvl <= LV.PlayerLevel() and LV.Legal(rec, LV.PlayerClass(), LV.PlayerLevel()) and (tonumber(off.pct) or 0) > 0 then
        return 2, off.pct, off.pct, off.spec
    end
    if (it.price or 0) > 0 then return 1, it.price end
end
local KINDS = { "vendor", "offspec", "wait", "upgrade", "upgrade" }

-- items[i] = {id, price, link} -> index, "upgrade"|"wait"|"offspec"|"vendor", gear % | nil, off-spec name | nil. A plan item beats a gear
-- upgrade you can wear now, which beats one that waits on a level, which beats an off-spec upgrade, which beats the highest vendor price.
function O.QuestPick(items)
    local best, bk, bv, bpct, bspec
    for i, it in ipairs(items) do
        local k, v, pct, spec = verdict(it)
        if k and (not bk or k > bk or (k == bk and v > bv)) then best, bk, bv, bpct, bspec = i, k, v, pct, spec end
    end
    if not best then return nil end
    return best, KINDS[bk], bk > 1 and bpct or nil, bspec
end

local function coinText(c)
    c = math.floor((tonumber(c) or 0) + 0.5)
    local out = {}
    if c >= 10000 then out[#out + 1] = string.format("%.0f gold", math.floor(c / 10000)) end
    if c % 10000 >= 100 then out[#out + 1] = string.format("%.0f silver", math.floor(c % 10000 / 100)) end
    if c % 100 > 0 or #out == 0 then out[#out + 1] = string.format("%.0f copper", c % 100) end
    return table.concat(out, " ")
end

-- choices: the items you pick one of; always: the ones the quest gives anyway. Judges both. -> nil (nothing to say) | { best, kind, pct, spec,
-- price (vendor kind), always (an always-given item is an upgrade), line (chat line: no item at all is an upgrade) }
function O.QuestJudge(choices, always)
    local best, kind, pct, spec = O.QuestPick(choices or {})
    if not best then return nil end
    local r = { best = best, kind = kind, pct = pct, spec = spec }
    for _, it in ipairs(always or {}) do
        local k = verdict(it)
        if k and k >= 2 then r.always = true end
    end
    if kind == "vendor" then
        r.price = choices[best].price
        if not r.always then r.line = string.format(L["TorporSim: no upgrade in these rewards - the best vendor price is %s"], coinText(r.price)) end
    end
    return r
end

local lastLine
local questMarks, tipHooked = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local function questButtons(log)
    local f = _G.QuestInfoRewardsFrame
    if f and type(f.RewardButtons) == "table" and #f.RewardButtons > 0 then return f.RewardButtons end
    local out = {}
    for i = 1, 10 do
        local b = _G["QuestInfoRewardsFrameQuestInfoItem" .. i] or _G[(log and "QuestLogItem" or "QuestRewardItem") .. i]
        if not b then break end
        out[i] = b
    end
    return out
end
local function questTip(btn)
    local t, tip = questMarks[btn], _G.GameTooltip
    if t and tip and pc(tip.IsOwned, tip, btn) ~= false then tip:AddLine(t, 0.2, 1, 0.2); tip:Show() end
end

-- F272: Alt-click a reward choice on the quest giver's panel to save it as this class's pick (QoL.lua takes it when hand-in is on)
local altHooked = setmetatable({}, { __mode = "k" })
local function questAltClick(btn)
    local Q = ns.QoL
    if not (Q and Q.SavePick) or btn.type ~= "choice" or not pc(_G.IsAltKeyDown) then return end
    local lk = pc(_G.GetQuestItemLink, "choice", pc(btn.GetID, btn))
    if Q.SavePick(pc(_G.GetQuestID), idOf(lk)) then
        print(string.format(L["TorporSim: %s saved as your class's pick for this quest"], lk or "?"))
        O.RefreshQuest(false)
    end
end
-- the Take button under the reward panel: names the pick (else the marked best); one hardware click = GetQuestReward(index)
local takeBtn, takeIdx
local function takeButton()
    local rp = _G.QuestFrameRewardPanel
    if takeBtn or not (rp and _G.CreateFrame) then return takeBtn end
    takeBtn = _G.CreateFrame("Button", "TorporSimQuestTake", rp, "UIPanelButtonTemplate")
    takeBtn:SetSize(200, 22); takeBtn:SetPoint("BOTTOM", rp, "BOTTOM", 0, 52)
    takeBtn:SetScript("OnClick", function() if takeIdx then pc(_G.GetQuestReward, takeIdx) end end)
    takeBtn:Hide()
    return takeBtn
end

-- log: the quest log's choices (else the quest giver's: detail or reward panel)
function O.RefreshQuest(log)
    local btns = questButtons(log)
    for _, b in ipairs(btns) do if questMarks[b] then questMarks[b] = nil; setBorder(b, false) end end
    if not log then takeIdx = nil; if takeBtn then takeBtn:Hide() end end
    if not opt("questReward", true) or inCombat() then return end
    local num, link = _G.GetNumQuestChoices, _G.GetQuestItemLink
    if log then num, link = _G.GetNumQuestLogChoices, _G.GetQuestLogItemLink end
    local n = tonumber((pc(num))) or 0
    if n < 2 then return end
    local items = {}
    for i = 1, n do
        local l = pc(link, "choice", i)
        local id = idOf(l)
        items[i] = { id = id, link = l, price = id and sellPrice(id) }
    end
    local given = {}
    local numR, linkR = _G.GetNumQuestRewards, link
    if log then numR = _G.GetNumQuestLogRewards end
    for i = 1, tonumber((pc(numR))) or 0 do -- the always-given items (unverified on Forever: see the evidence note)
        local l = pc(linkR, "reward", i)
        local id = idOf(l)
        given[#given + 1] = { id = id, link = l, price = id and sellPrice(id) }
    end
    local r = O.QuestJudge(items, given) or {}
    local best, kind, pct = r.best, r.kind, r.pct
    local saved = not log and ns.QoL and ns.QoL.Pick and ns.QoL.Pick(pc(_G.GetQuestID))
    for i, it in ipairs(items) do if saved and it.id == saved then best, kind = i, "pick" end end
    if not best then return end
    local btn
    for _, b in ipairs(btns) do if b.type == "choice" and pc(b.GetID, b) == best then btn = b end end
    if not btn and btns[best] and btns[best].type == nil then btn = btns[best] end
    if not btn then return end
    if kind == "pick" then
        questMarks[btn] = L["TorporSim: your class's saved pick"]
        setBorder(btn, true, "*")
    elseif kind == "upgrade" then
        questMarks[btn] = pct and string.format(L["TorporSim: best for you (%+.1f%%)"], pct) or L["TorporSim: best for you"]
        setBorder(btn, true, pct and string.format("%+.1f%%", pct) or "+")
    elseif kind == "wait" then
        questMarks[btn] = L["TorporSim: an upgrade when you reach its level"]
        setBorder(btn, true, "+")
    elseif kind == "offspec" then
        questMarks[btn] = string.format(L["TorporSim: an upgrade for your %s set"], tostring(r.spec or "off-spec"))
        setBorder(btn, true, "+")
    else
        questMarks[btn] = L["TorporSim: best vendor value"]
        setBorder(btn, true, "|TInterface\\MoneyFrame\\UI-GoldIcon:0|t")
        if kind == "vendor" and r.line then -- once per reward set (the panel refreshes on every redraw)
            local key = {}
            for _, it in ipairs(items) do key[#key + 1] = tostring(it.id) end
            key = (log and "l" or "g") .. table.concat(key, ",")
            if key ~= lastLine then lastLine = key; print(r.line) end
        end
    end
    if btn.HookScript and not tipHooked[btn] then tipHooked[btn] = true; btn:HookScript("OnEnter", questTip) end
    if not log then
        for _, b in ipairs(btns) do if b.HookScript and not altHooked[b] then altHooked[b] = true; b:HookScript("OnClick", questAltClick) end end
        local rp, tb = _G.QuestFrameRewardPanel, takeButton()
        -- a gold-cost quest keeps Blizzard's expensive-quest confirmation: no Take button (spec 4.3)
        if tb and rp and pc(rp.IsShown, rp) and (tonumber((pc(_G.GetQuestMoneyToGet))) or 0) <= 0 then
            takeIdx = best
            local nm = tostring(pc(link, "choice", best) or ""):match("%[(.-)%]") or "?"
            tb:SetText(string.format(L["Take %s"], nm)); tb:Show()
        end
    end
    return btn
end

---------------------------------------------------------------- custom-content badge + tint on the quest frames (F076)
-- "custom": only means the guild's quest data does not list this id. The data builder drops nameless and Horde-only quests, so this is NOT proof of custom content; the badge says only what is verifiable.
local CUSTOM_RGB, TITLE_RGB = { 0.75, 0.45, 1 }, { 1, 0.82, 0 }
local questBadgeFS, questPainted, qCount = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
O.MIN_QUESTS = 500 -- a loaded but empty/partial quest table must not mark every quest custom
function O.QuestKind(id)
    id = tonumber(id)
    local QG = ns.QuestGraph
    if not id or id <= 0 or not (QG and QG.Graph and QG.Entry) then return nil end
    local ok, g = pcall(QG.Graph)
    if not (ok and type(g) == "table" and type(g.q) == "table" and next(g.q) ~= nil) then return nil end
    local n = qCount[g.q]
    if not n then n = 0; for _ in pairs(g.q) do n = n + 1 end; qCount[g.q] = n end
    if n < O.MIN_QUESTS then return nil end
    local ok2, e = pcall(QG.Entry, id)
    if ok2 and e == nil then return "custom" end
    return nil
end
local function currentQuestId(log)
    if log then
        local sel = tonumber((pc(_G.GetQuestLogSelection or function() end)))
        if not sel or sel <= 0 or not _G.GetQuestLogTitle then return nil end
        local r = { pcall(_G.GetQuestLogTitle, sel) } -- pc() keeps only 7 results; the id is the 8th (+1 for pcall's flag)
        return r[1] and tonumber(NS(r[9])) or nil
    end
    return tonumber((pc(_G.GetQuestID or function() end)))
end
local function paintBadge(title, kind)
    if not kind and not questPainted[title] then return end -- never touch a title we did not paint
    questPainted[title] = kind and true or nil
    local c = kind and CUSTOM_RGB or TITLE_RGB
    pc(title.SetTextColor, title, c[1], c[2], c[3])
    local fs = questBadgeFS[title]
    if kind and not fs then
        local parent = pc(title.GetParent, title)
        if parent and parent.CreateFontString then
            fs = pc(parent.CreateFontString, parent, nil, "OVERLAY", "GameFontNormalSmall")
            if fs then pc(fs.SetPoint, fs, "TOPRIGHT", title, "TOPRIGHT", 0, 0); questBadgeFS[title] = fs end
        end
    end
    if fs then
        if kind then pc(fs.SetText, fs, L["Not in guild data"]); pc(fs.SetTextColor, fs, c[1], c[2], c[3]); pc(fs.Show, fs)
        else pc(fs.SetText, fs, ""); pc(fs.Hide, fs) end
    end
end
-- log: the quest log's detail pane, else the quest giver's frames. Returns "custom" or nil.
function O.RefreshQuestBadge(log)
    local title = log and (_G.QuestInfoTitleHeader or _G.QuestLogQuestTitle) or _G.QuestInfoTitleHeader
    if not (title and title.SetTextColor) then return nil end
    if inCombat() then return nil end -- leave the frame as it is
    local kind = nil
    if opt("questBadge", true) then kind = O.QuestKind(currentQuestId(log)) end
    paintBadge(title, kind)
    return kind
end

---------------------------------------------------------------- hooking (PLAYER_LOGIN only)
function O.Install()
    if _G.CharacterFrame and not hooked.char and _G.CharacterFrame.HookScript then
        hooked.char = true
        _G.CharacterFrame:HookScript("OnShow", function() O.RefreshBadges(); pcall(O.RefreshEnchants) end)
        if _G.CreateFrame then
            local b = _G.CreateFrame("Button", "TorporSimCharButton", _G.CharacterFrame, "UIPanelButtonTemplate")
            b:SetSize(70, 20); b:SetPoint("TOPRIGHT", _G.CharacterFrame, "TOPRIGHT", -40, -34)
            b:SetText("TorporSim")
            b:SetScript("OnClick", O.TogglePanel)
        end
    end
    if _G.hooksecurefunc then
        if _G.LootFrame_Update and not hooked.loot then hooked.loot = true; _G.hooksecurefunc("LootFrame_Update", O.RefreshLoot) end
        for i = 1, 4 do
            local f = _G["GroupLootFrame" .. i]
            if f and f.HookScript and not hooked["roll" .. i] then
                hooked["roll" .. i] = true
                f:HookScript("OnShow", function(self) O.RefreshRoll(self) end)
            end
        end
        -- quest rewards: QuestInfo (giver detail/reward and the log), the classic quest log, the reward panel
        if _G.QuestInfo_Display and not hooked.questInfo then
            hooked.questInfo = true
            _G.hooksecurefunc("QuestInfo_Display", Guard("Overlay.QuestInfo", function()
                local qi = _G.QuestInfoFrame
                O.RefreshQuest(qi and qi.questLog and true or false)
                O.RefreshQuestBadge(qi and qi.questLog and true or false)
            end))
        end
        if _G.QuestLog_UpdateQuestDetails and not hooked.questLog then
            hooked.questLog = true
            _G.hooksecurefunc("QuestLog_UpdateQuestDetails", Guard("Overlay.QuestLog", function() O.RefreshQuest(true); O.RefreshQuestBadge(true) end))
        end
    end
    local rp = _G.QuestFrameRewardPanel
    if rp and rp.HookScript and not hooked.questPanel then
        hooked.questPanel = true
        rp:HookScript("OnShow", Guard("Overlay.QuestPanel", function() O.RefreshQuest(false); O.RefreshQuestBadge(false) end))
    end
    if _G.hooksecurefunc and _G.MerchantFrame_UpdateMerchantInfo and not hooked.merchant then
        hooked.merchant = true
        _G.hooksecurefunc("MerchantFrame_UpdateMerchantInfo", Guard("Overlay.Merchant", O.RefreshMerchant))
        if _G.MerchantFrame_UpdateBuybackInfo then _G.hooksecurefunc("MerchantFrame_UpdateBuybackInfo", Guard("Overlay.Merchant", O.RefreshMerchant)) end -- clears the tints
    end
    O.InstallAH()
    O.RegisterTools()
    O.InstallBags() -- no snapshot here: bags are still empty at PLAYER_LOGIN; the first OWNED/BAG_UPDATE_DELAYED scan primes
end
function O.InstallBags()
    if opt("bags", false) and _G.hooksecurefunc and _G.ContainerFrame_Update and not hooked.bags then
        hooked.bags = true
        _G.hooksecurefunc("ContainerFrame_Update", O.RefreshBags)
    end
end

function O.OnEvent(event, arg)
    if event == "PLAYER_LOGIN" then O.Install(); loginAt = nowT(); O.NoteWorn(); O.ArrivalScan() -- first scan primes the snapshot
    elseif event == "ADDON_LOADED" and arg == "Blizzard_AuctionHouseUI" then O.InstallAH() -- load-on-demand: its mixin exists from here
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        O.NoteWorn()
        if ns.Enchants and ns.Enchants.Prune then pcall(ns.Enchants.Prune) end
        O.RefreshBadges(); pcall(O.RefreshEnchants); panelRefresh()
    elseif event == "ADDON_RESTRICTION_STATE_CHANGED" or event == "PLAYER_LEVEL_UP" then
        if panel and panelVisible() then panelRefresh() end -- the stat totals change with combat, buffs and levels
    elseif event == "PLAYER_REGEN_ENABLED" then
        O.OnRegen()
        if panel and panelVisible() then panelRefresh() end
    elseif event == "BAG_UPDATE_DELAYED" then O.ArrivalScan(); if not ns.On then O.Scan() end
    elseif event == "LOOT_OPENED" then O.RefreshLoot()
    elseif event == "LOOT_CLOSED" then O.ClearLoot()
    elseif event == "QUEST_COMPLETE" then -- after Blizzard has laid out the reward buttons
        local T = _G.C_Timer
        if T and T.After then T.After(0, Guard("Overlay.QuestComplete", function() O.RefreshQuest(false) end)) else O.RefreshQuest(false) end
    end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED", "LOOT_OPENED", "LOOT_CLOSED", "QUEST_COMPLETE",
        "ADDON_RESTRICTION_STATE_CHANGED", "PLAYER_LEVEL_UP" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Overlay.OnEvent", function(_, e, a) O.OnEvent(e, a) end))
end
if ns.On then
    ns.On("PLAN", function() O.RefreshBadges(); pcall(O.RefreshEnchants); panelRefresh() end)
    -- OWNED fires after Wanted.lua drops its owned cache, so the scan never reads stale bags
    ns.On("OWNED", function() O.RefreshBadges(); panelRefresh(); O.Scan() end)
    ns.On("OPTIONS", function() O.InstallBags(); O.RefreshBadges(); pcall(O.RefreshEnchants) end)
end
