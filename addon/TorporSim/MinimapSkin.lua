-- TorporSim: minimap skin (F325). Blizzard's Minimap stays and is restyled in place: square or round mask, an addon-button tray,
-- coordinates under it and wheel zoom. F253 pins (MapLayer.lua) keep working: they hang on the same Minimap frame.
-- Taint rules: Minimap:SetMaskTexture / SetZoom and HookScript only (the Minimap's own scripts are never replaced); buttons are
-- LibDBIcon-style children ("LibDBIcon10_*"), reparented out of combat and put back when the tray is switched off. Nothing protected.
-- Square shape: GetMinimapShape() (the convention addon buttons read) answers "SQUARE", so their buttons sit on the corners.
-- Everything is off by default: a fresh install shows Blizzard's minimap untouched. Settings > Frames > Minimap; John tools (F300)
-- at the bottom. TorporSimDB.minimapskin (account): shape ("round"|"square"), coords, wheel, tray.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local M = { collected = {}, pending = false }
ns.MinimapSkin = M

M.MASK = { round = "Textures\\MinimapMask", square = "Interface\\BUTTONS\\WHITE8X8" }
M.SHAPES = { "round", "square" }
M.PREFIX = "^LibDBIcon10_" -- only addon buttons that follow the LibDBIcon naming; Blizzard's own buttons are never touched
M.COLS, M.CELL = 5, 34
local DEF = { shape = "round", coords = false, wheel = false, tray = false }

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function Th() return ns.Theme end
local function mm() local m = _G.Minimap; if type(m) == "table" and m.GetChildren then return m end end

function M.Cfg()
    local a = acct()
    if type(a.minimapskin) ~= "table" then a.minimapskin = {} end
    local c = a.minimapskin
    for k, v in pairs(DEF) do if type(c[k]) ~= type(v) then c[k] = v end end
    if not M.MASK[c.shape] then c.shape = "round" end
    return c
end

---------------------------------------------------------------- shape
function M.ApplyShape()
    local m = mm()
    local c = M.Cfg()
    if not (m and type(m.SetMaskTexture) == "function") then return false end
    if c.shape == "round" and not M.shapeTouched then return true end -- never touched: Blizzard's own mask stays
    pcall(m.SetMaskTexture, m, M.MASK[c.shape])
    M.shapeTouched = true
    local square = c.shape == "square"
    _G.GetMinimapShape = function() return square and "SQUARE" or "ROUND" end
    return true
end
function M.SetShape(shape)
    if not M.MASK[shape] then return nil, "shape must be round or square" end
    M.Cfg().shape = shape
    M.shapeTouched = true
    M.ApplyShape()
    return true
end

---------------------------------------------------------------- wheel zoom (HookScript: Blizzard's handler is left alone)
local function onWheel(_, delta)
    if not M.Cfg().wheel then return end
    local m = mm()
    if not (m and type(m.GetZoom) == "function" and type(m.SetZoom) == "function") then return end
    local ok, z = pcall(m.GetZoom, m)
    if not (ok and type(z) == "number") then return end
    local okL, n = pcall(m.GetZoomLevels, m)
    local top = (okL and tonumber(n) or 6) - 1
    delta = tonumber(delta) or 0
    local nz = z + (delta > 0 and 1 or delta < 0 and -1 or 0)
    if nz < 0 then nz = 0 elseif nz > top then nz = top end
    if nz ~= z then pcall(m.SetZoom, m, nz) end
end
function M.ApplyWheel()
    local m = mm()
    if not (m and m.EnableMouseWheel) then return false end
    local c = M.Cfg()
    if c.wheel then
        if M.wheelWas == nil then M.wheelWas = (m.IsMouseWheelEnabled and m:IsMouseWheelEnabled()) and true or false end
        m:EnableMouseWheel(true)
        if not M.wheelHooked and m.HookScript then M.wheelHooked = pcall(m.HookScript, m, "OnMouseWheel", onWheel) end
    elseif M.wheelWas ~= nil then
        m:EnableMouseWheel(M.wheelWas)
        M.wheelWas = nil
    end
    return true
end
function M.SetWheel(on) M.Cfg().wheel = on and true or false; M.ApplyWheel(); return true end

---------------------------------------------------------------- coordinates
function M.CoordText()
    local C = _G.C_Map
    if not (C and C.GetBestMapForUnit and C.GetPlayerMapPosition) then return "" end
    local ok, map = pcall(C.GetBestMapForUnit, "player")
    if not (ok and map) or secret(map) then return "" end
    local ok2, pos = pcall(C.GetPlayerMapPosition, map, "player")
    if not (ok2 and type(pos) == "table" and pos.GetXY) then return "" end
    local ok3, x, y = pcall(pos.GetXY, pos)
    if not ok3 or type(x) ~= "number" or type(y) ~= "number" or secret(x) or secret(y) or (x == 0 and y == 0) then return "" end
    return string.format("%.1f, %.1f", x * 100, y * 100) -- %.1f, never %d: the client overflows on %d
end
function M.UpdateCoords() if M.coordText then M.coordText:SetText(M.CoordText()) end end
local function buildCoords()
    local m = mm()
    if M.coordFrame or not (m and _G.CreateFrame) then return end
    local f = _G.CreateFrame("Frame", "TorporSimMMCoordsFrame", m)
    f:SetSize(90, 14)
    f:SetPoint("TOP", m, "BOTTOM", 0, -2)
    local fs = f:CreateFontString("TorporSimMMCoords", "OVERLAY", "GameFontNormalSmall")
    fs:SetAllPoints(f)
    f:SetScript("OnUpdate", function(self, dt)
        self.acc = (self.acc or 0) + (tonumber(dt) or 0)
        if self.acc >= 0.5 then self.acc = 0; M.UpdateCoords() end
    end)
    M.coordFrame, M.coordText = f, fs
end
function M.ApplyCoords()
    if M.Cfg().coords then
        buildCoords()
        if M.coordFrame then M.coordFrame:Show(); M.UpdateCoords() end
    elseif M.coordFrame then M.coordFrame:Hide() end
    if M.coordText and M.coordText.Show and not M.Cfg().coords then M.coordText:Hide() end
end
function M.SetCoords(on) M.Cfg().coords = on and true or false; M.ApplyCoords(); return true end

---------------------------------------------------------------- addon-button tray
local function layout()
    if not M.tray then return end
    local n = 0
    for _, e in ipairs(M.collected) do
        local i = n
        n = n + 1
        e.btn:ClearAllPoints()
        e.btn:SetPoint("TOPLEFT", M.tray, "TOPLEFT", 4 + (i % M.COLS) * M.CELL, -4 - math.floor(i / M.COLS) * M.CELL)
    end
    local rows = math.max(1, math.ceil(n / M.COLS))
    M.tray:SetSize(8 + math.min(math.max(n, 1), M.COLS) * M.CELL, 8 + rows * M.CELL)
end
local function buildTray()
    local m = mm()
    if M.tray or not (m and _G.CreateFrame) then return end
    local t = _G.CreateFrame("Frame", "TorporSimMMTray", _G.UIParent)
    t:SetFrameStrata("MEDIUM")
    t:SetPoint("TOPRIGHT", m, "BOTTOMRIGHT", 0, -18)
    local bg = t:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(t)
    bg:SetTexture((Th() and Th().WHITE8) or "Interface\\Buttons\\WHITE8X8")
    bg:SetVertexColor(0.05, 0.05, 0.07, 0.85)
    t:Hide()
    M.tray = t
    local b = _G.CreateFrame("Button", "TorporSimMMToggle", m)
    b:SetSize(16, 16)
    b:SetPoint("BOTTOMLEFT", m, "BOTTOMLEFT", 2, 2)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetAllPoints(b); fs:SetText("+")
    b:SetScript("OnClick", function() M.ToggleTray() end)
    b:SetScript("OnEnter", function(self)
        if _G.GameTooltip then _G.GameTooltip:SetOwner(self, "ANCHOR_LEFT"); _G.GameTooltip:SetText("Addon buttons (" .. M.TrayCount() .. ")"); _G.GameTooltip:Show() end
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    M.toggle = b
end
function M.TrayCount() return #M.collected end
function M.ToggleTray()
    if not M.tray then return false end
    M.tray:SetShown(not M.tray:IsShown())
    return M.tray:IsShown()
end
function M.Collect()
    local m = mm()
    if not (m and M.Cfg().tray) then return 0 end
    if combat() then M.pending = true; return 0 end
    buildTray()
    if not M.tray then return 0 end
    local have = {}
    for _, e in ipairs(M.collected) do have[e.btn] = true end
    local added = 0
    for _, ch in ipairs({ m:GetChildren() }) do
        local name = ch.GetName and ch:GetName()
        if type(name) == "string" and name:find(M.PREFIX) and not have[ch] then
            local ok, p, rel, rp, x, y = pcall(ch.GetPoint, ch, 1)
            M.collected[#M.collected + 1] = { btn = ch, point = ok and { p, rel, rp, x, y } or nil, shown = not (ch.IsShown and ch:IsShown() == false) }
            ch:SetParent(M.tray)
            added = added + 1
        end
    end
    M.pending = false
    if M.toggle then M.toggle:Show() end
    layout()
    return added
end
function M.Release()
    if combat() then M.pending = true; return false end
    local m = mm()
    if not m then return false end
    for _, e in ipairs(M.collected) do
        e.btn:SetParent(m)
        e.btn:ClearAllPoints()
        local p = e.point
        if p and p[1] then pcall(e.btn.SetPoint, e.btn, p[1], p[2] or m, p[3] or p[1], p[4] or 0, p[5] or 0) else e.btn:SetPoint("TOPLEFT", m, "TOPLEFT", 0, 0) end
        if e.shown then e.btn:Show() else e.btn:Hide() end -- a button the user hid (LibDBIcon hide) stays hidden
    end
    M.collected = {}
    if M.tray then M.tray:Hide() end
    if M.toggle then M.toggle:Hide() end
    M.pending = false
    return true
end
function M.SetTray(on)
    M.Cfg().tray = on and true or false
    if on then M.Collect() else M.Release() end
    return true
end

function M.Apply() M.ApplyShape(); M.ApplyWheel(); M.ApplyCoords(); M.Collect() end

---------------------------------------------------------------- events
function M.OnEvent(e)
    if e == "PLAYER_LOGIN" or e == "PLAYER_ENTERING_WORLD" then
        M.Apply()
        if e == "PLAYER_LOGIN" and _G.C_Timer and _G.C_Timer.After then
            _G.C_Timer.After(3, function() M.Collect() end) -- buttons made by addons that load after us
            _G.C_Timer.After(10, function() M.Collect() end)
        end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if M.pending then if M.Cfg().tray then M.Collect() else M.Release() end end
    elseif e == "ADDON_LOADED" then
        if M.Cfg().tray then M.Collect() end
    end
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) M.OnEvent(e) end)
        M.eventFrame = f
    end)
end

---------------------------------------------------------------- Settings > Frames > Minimap
local function check(parent, key, x, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptCB_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local t = cb.Text or _G["TorporSimOptCB_" .. key .. "Text"]
    if t then t:SetText(label) end
    cb.tooltipText = tip
    cb:SetChecked(get())
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
end
function M.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Minimap")
    local dy = y - 34
    check(parent, "mmsquare", 16, dy, "Square minimap", function() return M.Cfg().shape == "square" end,
        function(v) M.SetShape(v and "square" or "round") end, "Square mask instead of round. Addon buttons follow the corners.")
    dy = dy - 26
    check(parent, "mmtray", 16, dy, "Collect addon buttons in a tray", function() return M.Cfg().tray end, M.SetTray,
        "Addon minimap buttons (LibDBIcon style) move into a small tray opened with the + button. Switching off puts them back.")
    dy = dy - 26
    check(parent, "mmcoords", 16, dy, "Coordinates under the minimap", function() return M.Cfg().coords end, M.SetCoords,
        "Your map position, one decimal. Blank where the client gives none (instances).")
    dy = dy - 26
    check(parent, "mmwheel", 16, dy, "Mouse wheel zooms the minimap", function() return M.Cfg().wheel end, M.SetWheel,
        "Scroll over the minimap to zoom in and out.")
    dy = dy - 30
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("minimap.status", { kind = "read", desc = "TorporSim minimap skin: shape, addon-button tray, coordinates, wheel zoom",
        returns = "{ shape, tray, tray_buttons, coords, wheel_zoom }",
        run = function() local c = M.Cfg(); return { shape = c.shape, tray = c.tray, tray_buttons = M.TrayCount(), coords = c.coords, wheel_zoom = c.wheel } end })
    Tools.Register("minimap.set_shape", { kind = "action", desc = "Round or square minimap mask",
        args = { shape = { type = "enum", req = true, values = M.SHAPES } }, run = function(a) return M.SetShape(a.shape) end })
    Tools.Register("minimap.set_tray", { kind = "action", desc = "Collect addon minimap buttons in a tray (off puts them back)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return M.SetTray(a.on) end })
    Tools.Register("minimap.set_coords", { kind = "action", desc = "Coordinates under the minimap",
        args = { on = { type = "boolean", req = true } }, run = function(a) return M.SetCoords(a.on) end })
    Tools.Register("minimap.set_wheel_zoom", { kind = "action", desc = "Mouse wheel zoom on the minimap",
        args = { on = { type = "boolean", req = true } }, run = function(a) return M.SetWheel(a.on) end })
end

return M
