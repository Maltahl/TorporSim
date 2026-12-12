-- TorporSim: cursor trails (F341), cosmetic. Off by default, never drawn in combat, no combat log, nothing of Blizzard's touched.
-- A small pool of textures on one driver frame follows GetCursorPosition (throttled to ~30 reads a second) and fades out when the
-- cursor rests. Settings (account): TorporSimDB.cursor = { on, style, len }. Settings > Look > Cursor trail; John tools (F300) at the bottom.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = { dots = {}, pts = {}, built = false, inCombat = false }
ns.Cursor = C

C.MAX = 24 -- hard cap of pooled textures
C.LEN_MIN, C.LEN_MAX, C.LEN_DEF = 6, 24, 14
C.STEP = 0.033 -- seconds between cursor reads
C.LIFE = 0.45 -- seconds a point lives
C.STYLES = { "spark", "comet", "dots" }
local LOOK = { -- colour and size by style
    spark = { 1.0, 0.82, 0.30, 14 }, comet = { 0.45, 0.80, 1.0, 18 }, dots = { 0.85, 0.85, 0.90, 8 },
}
local TEX = "Interface\\Buttons\\WHITE8X8"

local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function isStyle(s) for _, v in ipairs(C.STYLES) do if v == s then return true end end return false end

function C.Cfg()
    local a = acct()
    if type(a.cursor) ~= "table" then a.cursor = {} end
    local c = a.cursor
    if type(c.on) ~= "boolean" then c.on = false end
    if not isStyle(c.style) then c.style = "spark" end
    local n = tonumber(c.len)
    if not n or n ~= n then n = C.LEN_DEF end
    c.len = math.max(C.LEN_MIN, math.min(C.LEN_MAX, math.floor(n)))
    return c
end
function C.On() return C.Cfg().on == true end

local parent, driver
local function build()
    if C.built or not _G.CreateFrame then return end
    local P = _G.UIParent
    if not P then return end
    parent = P
    driver = _G.CreateFrame("Frame", "TorporSimCursorDriver", P)
    if driver.SetFrameStrata then driver:SetFrameStrata("TOOLTIP") end
    if driver.EnableMouse then driver:EnableMouse(false) end
    C.driver, C.built = driver, true
    C.acc = 0
    driver:SetScript("OnUpdate", function(_, dt) C.Tick(dt) end)
end

local function dot(i)
    local d = C.dots[i]
    if d then return d end
    if i > C.MAX or not driver then return nil end
    d = driver:CreateTexture(nil, "OVERLAY")
    d:SetTexture(TEX)
    d:Hide()
    C.dots[i] = d
    return d
end

function C.Clear()
    C.pts, C.lx, C.ly = {}, nil, nil
    for _, d in ipairs(C.dots) do d:Hide() end
end

local function scale()
    local s = parent and parent.GetEffectiveScale and parent:GetEffectiveScale()
    return (type(s) == "number" and s > 0) and s or 1
end

function C.Paint(t)
    local look = LOOK[C.Cfg().style]
    local keep, pts = {}, C.pts
    for _, p in ipairs(pts) do if t - p.t < C.LIFE then keep[#keep + 1] = p end end
    local len = C.Cfg().len
    while #keep > len do table.remove(keep, 1) end
    C.pts = keep
    local n = #keep
    for i = 1, math.max(n, #C.dots) do
        local p = keep[i]
        if p then
            local d = dot(i)
            if d then
                local age = (t - p.t) / C.LIFE
                local size = look[4] * (0.35 + 0.65 * i / n)
                d:ClearAllPoints()
                d:SetPoint("CENTER", parent, "BOTTOMLEFT", p.x, p.y)
                d:SetSize(size, size)
                d:SetVertexColor(look[1], look[2], look[3], math.max(0, 1 - age) * 0.8)
                d:Show(); C.dirty = true
            end
        elseif C.dots[i] then C.dots[i]:Hide() end
    end
end

function C.Tick(dt)
    if not C.On() or C.inCombat or combat() then
        if #C.pts > 0 or C.dirty then C.Clear(); C.dirty = false end
        return
    end
    dt = tonumber(dt) or 0
    C.clock = (C.clock or 0) + dt -- real elapsed time, so the fade does not depend on the frame rate
    C.acc = (C.acc or 0) + dt
    if C.acc < C.STEP then return end
    C.acc = 0
    local x, y
    if type(_G.GetCursorPosition) == "function" then x, y = _G.GetCursorPosition() end
    if type(x) == "number" and type(y) == "number" then
        local s = scale()
        x, y = x / s, y / s
        local lx, ly = C.lx, C.ly -- the last place seen, kept after its point faded, so a resting cursor adds nothing
        if not lx or math.abs(lx - x) + math.abs(ly - y) >= 2 then
            C.pts[#C.pts + 1] = { x = x, y = y, t = C.clock }
            C.lx, C.ly = x, y
        end
    end
    C.Paint(C.clock)
end

function C.SetOn(on)
    C.Cfg().on = on == true
    if C.On() then build() else C.Clear() end
    if C.Refresh then C.Refresh() end
    return true
end
function C.SetStyle(s)
    if not isStyle(s) then return false end
    C.Cfg().style = s
    if C.Refresh then C.Refresh() end
    return true
end

function C.OnEvent(e)
    if e == "PLAYER_REGEN_DISABLED" then C.inCombat = true; C.Clear()
    elseif e == "PLAYER_REGEN_ENABLED" then C.inCombat = false
    elseif e == "PLAYER_LOGIN" then C.inCombat = combat(); if C.On() then build() end end
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) C.OnEvent(e) end)
        C.eventFrame = f
    end)
end

---------------------------------------------------------------- Settings > Look > Cursor trail
function C.SettingsRows(parent2, y)
    local h = parent2:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Cursor trail")
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptCurOn", parent2, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y - 34)
    local t = cb.Text or _G.TorporSimOptCurOnText
    if t then t:SetText("Cursor trail (cosmetic, hidden in combat)") end
    cb.tooltipText = "A short fading trail behind the mouse cursor. Off by default and never drawn in combat."
    cb:SetChecked(C.On())
    cb:SetScript("OnShow", function(self) self:SetChecked(C.On()) end)
    cb:SetScript("OnClick", function(self) C.SetOn(self:GetChecked() and true or false) end)
    local Tm = ns.Theme
    local btn = Tm and Tm.Button and Tm.Button(parent2, "Style: " .. C.Cfg().style, 130, function()
        local cur = C.Cfg().style
        for i, s in ipairs(C.STYLES) do if s == cur then C.SetStyle(C.STYLES[i % #C.STYLES + 1]); break end end
    end)
    if btn then
        btn:SetPoint("TOPLEFT", 32, y - 64)
        C.Refresh = function() if btn.SetText then btn:SetText("Style: " .. C.Cfg().style) end end
    end
    return 100
end

---------------------------------------------------------------- John tools (F300): settings only
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("cursor.status", { kind = "read", desc = "TorporSim cursor trail: on, style, length",
        returns = "{ on, style, len }", run = function() local c = C.Cfg(); return { on = C.On(), style = c.style, len = c.len } end })
    Tools.Register("cursor.set_on", { kind = "action", desc = "Turn the cosmetic cursor trail on or off (never drawn in combat)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return C.SetOn(a.on) end })
    Tools.Register("cursor.set_style", { kind = "action", desc = "Pick the cursor trail style",
        args = { style = { type = "enum", req = true, values = C.STYLES } }, run = function(a) return C.SetStyle(a.style) end })
end

return C
