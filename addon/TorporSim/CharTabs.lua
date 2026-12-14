-- TorporSim: Characters, Gear Planner and Sim plan as tabs of Blizzard's CharacterFrame (F313), and a TorporSim pane inside InspectFrame.
-- Own tab buttons under the character sheet open the pages' existing panes (single instance: the main window hands them over and takes
-- them back); while this is on the main window's tab list leaves the three pages out. Settings > Windows (and the pane's button) switch back.
-- Taint rules: HookScript / hooksecurefunc only (never SetScript on Blizzard's frames, never replace a function); our frames are children
-- of theirs, so equip clicks and every secure button on the sheet stay Blizzard's. The inspect pane only reads what the player's own
-- open Inspect window already loaded: it never calls NotifyInspect (F198 rule: never inspect while the player has InspectFrame open).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local CT = { buttons = {}, built = {}, host = nil }
ns.CharTabs = CT

CT.order = { "chars", "level", "gear" }
CT.LABEL = { chars = "Characters", level = "Gear Planner", gear = "Sim plan" }
CT.HOST_W, CT.HOST_INSET = 700, { 0, -30, 0, 0 }

local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b = pcall(f, ...)
    if ok then return a, b end
end
local function combat() return pc(_G.InCombatLockdown) and true or false end

-- saved per account; on unless switched off
function CT.On() return not (type(_G.TorporSimDB) == "table" and _G.TorporSimDB.charTabs == false) end
function CT.Set(v)
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    _G.TorporSimDB.charTabs = v and true or false
    CT.Apply()
end

---------------------------------------------------------------- character sheet
local function hostedSet()
    local s = {}
    for _, k in ipairs(CT.order) do s[k] = true end
    return s
end

local function paint()
    for k, b in pairs(CT.buttons) do
        local T = ns.Theme
        local on = k == CT.current
        if T and T.Backdrop then pcall(T.Backdrop, b, on and T.C.panel2 or T.C.panel, on and T.C.gold or T.C.border) end
    end
end

local function ensureHost()
    local CF, T = _G.CharacterFrame, ns.Theme
    if CT.host or not (CF and T and _G.CreateFrame) then return CT.host end
    local h = T.Panel(CF, T.C.panel, T.C.border)
    h:SetFrameStrata("HIGH")
    h:SetPoint("TOPLEFT", CF, "TOPLEFT", 4, -24); h:SetPoint("BOTTOMLEFT", CF, "BOTTOMLEFT", 4, 28); h:SetWidth(CT.HOST_W)
    h.title = T.Heading(h, "", 13); h.title:SetPoint("TOPLEFT", 10, -8)
    h.back = T.Button(h, L["Back to the TorporSim window"], 190, function() CT.Set(false) end, false, 20)
    h.back:SetPoint("TOPRIGHT", -8, -6)
    h.back.tip = L["Put these pages back in the TorporSim window (Settings > Windows turns it on again)"]
    h:Hide()
    CT.host = h
    return h
end

local function showPane(key)
    local h = ensureHost()
    if not h then return false end
    for _, k in ipairs(CT.order) do local p = ns.UI.Pane(k); if p and k ~= key then p:Hide() end end
    local pane, refresh = ns.UI.HostPane(key, h, CT.HOST_INSET)
    if not pane then return false end
    CT.built[key] = true
    pane:Show(); h.title:SetText(L[CT.LABEL[key]] or key); h:Show()
    CT.current, CT.pendingTab = key, nil
    if refresh then pcall(refresh) end
    paint()
    return true
end

function CT.Select(key)
    if not CT.On() or not CT.LABEL[key] then return false end
    if not CT.built[key] and combat() then CT.pendingTab = key; return false end -- building a page waits for the end of combat
    return showPane(key)
end

-- Blizzard's own tab (character, reputation, skills...) took the sheet back
function CT.OnBlizzardTab()
    CT.current = nil
    if CT.host then CT.host:Hide() end
    paint()
end

local function buttons()
    local CF, T = _G.CharacterFrame, ns.Theme
    if not (CF and T and _G.CreateFrame) then return end
    for i, k in ipairs(CT.order) do
        if not CT.buttons[k] then
            local b = T.Button(CF, L[CT.LABEL[k]], 104, function() if CT.current == k then CT.OnBlizzardTab() else CT.Select(k) end end, false, 22)
            b:SetPoint("TOPLEFT", CF, "BOTTOMLEFT", 12 + (i - 1) * 108, 2)
            b.tip = L["Opens on the character sheet; the TorporSim window no longer lists it (Settings > Windows)"]
            CT.buttons[k] = b
        end
    end
end

local hooked = {}
function CT.Apply()
    local on = CT.On()
    if ns.UI then
        ns.UI.OpenHosted = on and CT.Open or nil
        ns.UI.SetHosted(on and hostedSet() or {})
    end
    local CF = _G.CharacterFrame
    if CF and CF.HookScript and not hooked.show then
        hooked.show = true
        CF:HookScript("OnShow", function() pcall(CT.OnBlizzardTab) end) -- Blizzard opens on its own tab
    end
    if CF and type(_G.CharacterFrame_ShowSubFrame) == "function" and _G.hooksecurefunc and not hooked.sub then
        hooked.sub = true
        _G.hooksecurefunc("CharacterFrame_ShowSubFrame", function() pcall(CT.OnBlizzardTab) end)
    end
    if on then buttons() end
    for _, b in pairs(CT.buttons) do if on then b:Show() else b:Hide() end end
    if not on then
        CT.current = nil
        if CT.host then CT.host:Hide() end
        for _, k in ipairs(CT.order) do local p = ns.UI and ns.UI.Pane(k); if p and CT.built[k] then p:Hide() end end
    end
    paint()
end

-- UI.Open(key) for a hosted page: the character sheet opens on it. In combat with the sheet closed the open waits for
-- PLAYER_REGEN_ENABLED (ShowUIPanel on a closed sheet is blocked there); false tells the caller it did not open now.
function CT.Open(key)
    local CF = _G.CharacterFrame
    if not (CT.On() and CF and CT.LABEL[key]) then return false end
    if not (CF.IsShown and CF:IsShown()) then
        if combat() then CT.pendingOpen = key; return false end
        pc(_G.ShowUIPanel or CF.Show, CF)
    end
    CT.Select(key)
    return true
end

---------------------------------------------------------------- inspect pane
-- -> { name, class, level, score, ilvl, ench, enchOf } | nil, why. Reads the player's own open Inspect window only.
function CT.InspectCard()
    local IF, R = _G.InspectFrame, ns.Raid
    if not (IF and IF.IsShown and IF:IsShown() and IF.unit) then return nil, L["Inspect someone first"] end
    if not R then return nil, L["Not available"] end
    local u = IF.unit
    local cls, token = pc(_G.UnitClass, u)
    local avg = _G.C_PaperDollInfo and _G.C_PaperDollInfo.GetInspectItemLevel
    local ench, of = R.Enchants(u)
    return { name = pc(_G.UnitName, u), class = cls, token = token, level = tonumber(pc(_G.UnitLevel, u)) or 0, score = R.Score(u),
        ilvl = tonumber((avg and pc(avg, u))) or R.AvgItemLevel(u), ench = ench, enchOf = of }
end

local pane
local function buildInspect()
    local IF, T = _G.InspectFrame, ns.Theme
    if pane or not (IF and T and _G.CreateFrame) then return pane end
    local f = T.Panel(IF, T.C.panel, T.C.border)
    f:SetFrameStrata("HIGH")
    f:SetPoint("TOPLEFT", IF, "TOPLEFT", 8, -62); f:SetPoint("BOTTOMRIGHT", IF, "BOTTOMRIGHT", -8, 34)
    f.head = T.Heading(f, "TorporSim", 13); f.head:SetPoint("TOPLEFT", 10, -8)
    f.who = T.Text(f, "", T.C.muted); f.who:SetPoint("TOPLEFT", 10, -30); f.who:SetPoint("RIGHT", -10, 0)
    f.score = T.Text(f, "", T.C.text, true); f.score:SetPoint("TOPLEFT", 10, -54)
    f.ilvl = T.Text(f, "", T.C.text); f.ilvl:SetPoint("TOPLEFT", 10, -78)
    f.ench = T.Text(f, "", T.C.text); f.ench:SetPoint("TOPLEFT", 10, -96)
    f.note = T.Text(f, L["Read from this window only; nothing is sent."], T.C.muted); f.note:SetPoint("BOTTOMLEFT", 10, 10)
    f:Hide()
    pane = f
    return f
end
function CT.InspectRefresh()
    local f = buildInspect()
    if not f then return end
    local c, why = CT.InspectCard()
    if not c then f.who:SetText(why or ""); f.score:SetText(""); f.ilvl:SetText(""); f.ench:SetText(""); return end
    f.who:SetText(string.format("%s - %s %d", c.name or "?", c.class or "?", c.level))
    f.score:SetText(c.score and ns.Raid.Chip(c.score, c.level) or L["Score: items still loading"])
    f.ilvl:SetText(c.ilvl and string.format(L["Item level %.0f"], c.ilvl) or "")
    f.ench:SetText(string.format(L["Enchanted %d of %d"], c.ench or 0, c.enchOf or 0))
end
function CT.InspectToggle()
    local f = buildInspect()
    if not f then return end
    if f:IsShown() then f:Hide() else CT.InspectRefresh(); f:Show() end
end
function CT.HookInspect()
    local IF, T = _G.InspectFrame, ns.Theme
    if not (IF and IF.HookScript) then return end
    if not hooked.inspect then
        hooked.inspect = true
        IF:HookScript("OnShow", function() if pane then pane:Hide() end end) -- Blizzard opens on their own page
        if T and _G.CreateFrame then
            CT.inspectBtn = T.Button(IF, "TorporSim", 90, function() pcall(CT.InspectToggle) end, false, 22)
            CT.inspectBtn:SetPoint("TOPLEFT", IF, "BOTTOMLEFT", 12, 2)
            CT.inspectBtn.tip = L["Score, item level and enchants of this player"]
        end
    end
end

function CT.OnEvent(e)
    if e == "PLAYER_REGEN_ENABLED" then
        local k = CT.pendingTab
        if k then CT.pendingTab = nil; CT.Select(k) end
        local o = CT.pendingOpen
        if o then CT.pendingOpen = nil; CT.Open(o) end
    elseif e == "INSPECT_READY" then
        if pane and pane:IsShown() then pcall(CT.InspectRefresh) end
    else -- ADDON_LOADED / PLAYER_LOGIN: the frames exist now
        pcall(CT.Apply); pcall(CT.HookInspect)
    end
end

-- Settings > Windows: one box -> height used
function CT.SettingsRows(parent, y)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptCharTabs", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y - 6)
    local t = cb.Text or _G.TorporSimOptCharTabsText
    if type(t) == "table" then t:SetText(L["Characters, Gear Planner and Sim plan on the character sheet"]) end
    cb.tooltipText = L["On: these pages are tabs under the character sheet and leave the TorporSim window. Off: they are back in the TorporSim window."]
    cb:SetChecked(CT.On())
    cb:SetScript("OnShow", function(self) self:SetChecked(CT.On()) end)
    cb:SetScript("OnClick", function(self) CT.Set(self:GetChecked() and true or false) end)
    return 28
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "INSPECT_READY" }) do f:RegisterEvent(e) end
        f:SetScript("OnEvent", function(_, e) pcall(CT.OnEvent, e) end)
        CT.frame = f
    end)
end

---------------------------------------------------------------- John tools (F300): counts and switches only, never names
local TL = ns.Tools
if TL then
    TL.Register("chartabs.status", { kind = "read", desc = "Whether Characters, Gear Planner and Sim plan are tabs of the character sheet",
        returns = "{ on, tabs = { key } }", run = function()
            local t = {}
            for _, k in ipairs(CT.order) do t[#t + 1] = k end
            return { on = CT.On(), tabs = t }
        end })
    TL.Register("chartabs.set", { kind = "action", desc = "Put the three pages on the character sheet (true) or back in the TorporSim window (false)",
        args = { on = { type = "boolean", req = true } }, run = function(a) CT.Set(a.on); return true end })
    TL.Register("chartabs.open", { kind = "action", desc = "Open the character sheet on one of the three pages (or the TorporSim window when they are not on it)",
        args = { page = { type = "enum", values = { "chars", "level", "gear" }, req = true } }, run = function(a)
            -- 4.22.1 review: CT.Open also returns false when it queued the open for PLAYER_REGEN_ENABLED — then the
            -- main window must NOT queue too, or both fire and the wrong message prints
            if not CT.Open(a.page) and CT.pendingOpen ~= a.page then if ns.UI then ns.UI.Open(a.page) end end
            return true
        end })
    TL.Register("inspect.summary", { kind = "read", desc = "Score, item level and enchant count of the player you have open in the Inspect window (no name)",
        returns = "{ class, level, score, ilvl, ench, of }", run = function()
            local c, why = CT.InspectCard()
            if not c then error(why, 0) end
            return { class = c.token, level = c.level, score = c.score and tonumber(string.format("%.1f", c.score)), ilvl = c.ilvl and tonumber(string.format("%.0f", c.ilvl)),
                ench = c.ench, of = c.enchOf }
        end })
end

return CT
