-- TorporSim: TooltipSkin.lua (F327). GameTooltip styled in place, never replaced: a TooltipDataProcessor post-call for items (border
-- by quality) and units (border + name in class colour, guild line, "Target:" line, a thin health bar). Display only: nothing is
-- stored or sent about the units shown; the one saved value is the on/off switch (TorporSimDB.tooltipSkin, default on).
-- Forever: unit health and names can be secret in combat. The bar is a sink (MobHealth.Fill: StatusBar values only), no secret is
-- compared or put through arithmetic, a secret name or class is skipped. No frame is created in combat (the bar waits for the next
-- tooltip out of combat). Item lines stay with Tooltip.lua; this file only recolours.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local TS = { hooks = 0 }
ns.TooltipSkin = TS

local QUALITY = { [0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 }, [4] = { 0.64, 0.21, 0.93 }, [5] = { 1, 0.5, 0 } }
local GUILD, TARGET = { 0.25, 0.9, 0.25 }, { 0.9, 0.9, 0.9 }

local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function call(f, ...) if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function combat() return call(_G.InCombatLockdown) == true end
local function plainString(v) return not secret(v) and type(v) == "string" and v ~= "" and v or nil end

function TS.On() local d = _G.TorporSimDB; return not (type(d) == "table" and d.tooltipSkin == false) end
function TS.SetOn(v)
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    _G.TorporSimDB.tooltipSkin = v and true or false
    return true
end

local DEFAULT_BORDER = { 1, 1, 1 }
-- the tooltip is reused: every post-call starts from a clean state (no stale bar, default border)
local function reset(tip)
    if TS.bar then pcall(TS.bar.Hide, TS.bar) end
    if type(tip) == "table" then
        if type(tip.SetBackdropBorderColor) == "function" then pcall(tip.SetBackdropBorderColor, tip, 1, 1, 1, 1)
        elseif type(tip.NineSlice) == "table" and type(tip.NineSlice.SetBorderColor) == "function" then pcall(tip.NineSlice.SetBorderColor, tip.NineSlice, 1, 1, 1, 1) end
    end
end

local function border(tip, c)
    if not c then return false end
    if type(tip.SetBackdropBorderColor) == "function" then return pcall(tip.SetBackdropBorderColor, tip, c[1], c[2], c[3], 1) end
    local ns9 = tip.NineSlice
    if type(ns9) == "table" and type(ns9.SetBorderColor) == "function" then return pcall(ns9.SetBorderColor, ns9, c[1], c[2], c[3], 1) end
    return false
end

-- the item post-call: border by quality (GetItemInfo's third value)
function TS.Item(tip, data)
    if TS.bar then pcall(TS.bar.Hide, TS.bar) end
    if not TS.On() or type(tip) ~= "table" then return false end
    reset(tip)
    local id = data and not secret(data.id) and tonumber(data.id)
    if not id then return false end
    local ok, _, _, q = pcall(_G.GetItemInfo or error, id)
    q = ok and not secret(q) and tonumber(q) or nil
    return border(tip, q and QUALITY[q])
end

local function classColor(file)
    local rc = _G.RAID_CLASS_COLORS
    local c = file and type(rc) == "table" and rc[file]
    if type(c) == "table" and tonumber(c.r) then return { c.r, c.g, c.b } end
end

-- the health bar: built once, out of combat; filled by the sink only
local function healthBar(tip)
    if TS.bar then return TS.bar end
    if combat() or type(_G.CreateFrame) ~= "function" then return nil end
    local ok, b = pcall(_G.CreateFrame, "StatusBar", nil, tip)
    if not (ok and b) then return nil end
    pcall(b.SetHeight, b, 6)
    pcall(b.SetPoint, b, "TOPLEFT", tip, "BOTTOMLEFT", 4, 2)
    pcall(b.SetPoint, b, "TOPRIGHT", tip, "BOTTOMRIGHT", -4, 2)
    pcall(b.SetStatusBarTexture, b, "Interface\\TargetingFrame\\UI-StatusBar")
    TS.bar = b
    return b
end

function TS.Unit(tip, data)
    if TS.bar then pcall(TS.bar.Hide, TS.bar) end
    if not TS.On() or type(tip) ~= "table" then return false end
    reset(tip)
    local _, unit = call(tip.GetUnit, tip)
    unit = plainString(unit)
    if not unit then return false end
    local player = call(_G.UnitIsPlayer, unit)
    local file
    if player == true then local ok, _, f = pcall(_G.UnitClass or error, unit); file = ok and plainString(f) or nil end -- 2nd value: class file
    local col = player == true and classColor(file) or nil
    border(tip, col)
    local left1 = _G.GameTooltipTextLeft1
    if col and type(left1) == "table" and left1.SetTextColor then pcall(left1.SetTextColor, left1, col[1], col[2], col[3]) end
    if player == true then
        local guild = plainString(call(_G.GetGuildInfo, unit))
        if guild then tip:AddLine("<" .. guild .. ">", GUILD[1], GUILD[2], GUILD[3]) end
    end
    local tn = plainString(call(_G.UnitName, unit .. "target"))
    if tn then tip:AddLine("Target: " .. tn, TARGET[1], TARGET[2], TARGET[3]) end
    local b = healthBar(tip)
    if b then
        local MH = ns.MobHealth
        if MH and MH.Fill then pcall(MH.Fill, b, unit) end
        if col then pcall(b.SetStatusBarColor, b, col[1], col[2], col[3]) end
        pcall(b.Show, b)
    end
    return true
end

function TS.Hook()
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TS.hooked or not (TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType) then return false end
    TS.hooked = true
    local kinds = E.TooltipDataType
    if kinds.Item ~= nil then pcall(TDP.AddTooltipPostCall, kinds.Item, function(tip, data) pcall(TS.Item, tip, data) end); TS.hooks = TS.hooks + 1 end
    if kinds.Unit ~= nil then pcall(TDP.AddTooltipPostCall, kinds.Unit, function(tip, data) pcall(TS.Unit, tip, data) end); TS.hooks = TS.hooks + 1 end
    return true
end
TS.Hook()
do
    local ok, f = pcall(_G.CreateFrame or error, "Frame")
    if ok and f then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        pcall(f.SetScript, f, "OnEvent", function() pcall(TS.Hook) end)
    end
end

---------------------------------------------------------------- Settings row (Settings.lua calls SettingsRows)
function TS.SettingsRows(parent, y)
    local Tm = ns.Theme
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Tooltips")
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y - 34)
    local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 4, 0); fs:SetText("Style the game tooltip (quality border, class colours, guild and target lines, health bar)")
    cb:SetChecked(TS.On())
    cb:SetScript("OnClick", function(self) TS.SetOn(self:GetChecked() and true or false) end)
    return 56
end

---------------------------------------------------------------- John tools (F300): a switch and a status, results booleans and counts
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("tooltipskin.status", { kind = "read", desc = "TorporSim tooltip skin: on, health bar built, post-calls hooked",
        returns = "{ on, bar, hooks }", run = function() return { on = TS.On(), bar = TS.bar ~= nil, hooks = TS.hooks } end })
    Tools.Register("tooltipskin.set_on", { kind = "prepare", desc = "Turn the tooltip skin on or off (the player confirms with a click)",
        args = { on = { type = "boolean", req = true } },
        run = function(a) return { label = a.on and "Tooltip skin on" or "Tooltip skin off", click = function() TS.SetOn(a.on) end } end })
end
return TS
