-- TorporSim: action bars replacement (F318). Off by default for everyone (TorporSimDB.bars_on). Our bars replace MainMenuBar
-- (MainActionBar on newer clients) and MultiBarBottomLeft / MultiBarBottomRight / MultiBarRight / MultiBarLeft: a main bar of 12
-- SecureActionButtonTemplate buttons (type = "action", action = slot) paged by a state driver, and up to four extra bars on the
-- MultiBar slot ranges 61-72, 49-60, 25-36, 37-48. Buttons show the action icon, a range / no-mana / unusable tint, the cooldown
-- and an abbreviated keybind. Blizzard's bars are parked by the swap helper (Swap.Park, F306: alpha 0, mouse off, a hidden parent,
-- events kept), never hidden and never patched; switching off (Settings, John, Settings > Windows "Use Blizzard's action bars")
-- unparks them at once, so there is no reload. Edit Mode owns Blizzard's bar layout and we never move their frames.
-- Combat: attributes, SetPoint, Show / Hide and parking of secure frames wait for PLAYER_REGEN_ENABLED (one queued Apply).
-- Secrets: range, usable and cooldown values are only compared after issecretvalue says they are plain; a secret one leaves the
-- button untinted (the cooldown goes to the client's duration object). Keybinds are not rebound: the bindings still press
-- Blizzard's parked buttons, which hold the same actions. No combat log, no comms, nothing leaves the machine.
-- Settings > Frames > Action bars; John tools (F300) at the bottom. TorporSimDB.actionbars (account), bars_on.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local B = { bars = {}, buttons = {} }
ns.Bars = B

B.KEY = "bars"
B.N = 12
-- first = first action slot of the bar; cmd = binding command prefix; blizz = candidates, the first that exists is parked
B.LIST = {
    { key = "main", first = 1, cmd = "ACTIONBUTTON", blizz = { "MainActionBar", "MainMenuBar" }, spot = { "BOTTOM", 0, 40 }, label = "Main action bar" },
    { key = "b1", first = 61, cmd = "MULTIACTIONBAR1BUTTON", blizz = { "MultiBarBottomLeft" }, spot = { "BOTTOM", 0, 84 }, label = "Action bar 2 (bottom left)" },
    { key = "b2", first = 49, cmd = "MULTIACTIONBAR2BUTTON", blizz = { "MultiBarBottomRight" }, spot = { "BOTTOM", 0, 128 }, label = "Action bar 3 (bottom right)" },
    { key = "b3", first = 25, cmd = "MULTIACTIONBAR3BUTTON", blizz = { "MultiBarRight" }, spot = { "RIGHT", -44, 0 }, label = "Action bar 4 (right)" },
    { key = "b4", first = 37, cmd = "MULTIACTIONBAR4BUTTON", blizz = { "MultiBarLeft" }, spot = { "RIGHT", -88, 0 }, label = "Action bar 5 (left)" },
}
B.KEYS = { "main", "b1", "b2", "b3", "b4" }
B.EXTRA = { "b1", "b2", "b3", "b4" }
B.TICK = 0.2 -- seconds between range / usable repaints (no event says the target moved)
B.COL = { range = { 0.9, 0.2, 0.2 }, mana = { 0.3, 0.4, 1 }, unusable = { 0.4, 0.4, 0.4 } }
local DEF = { size = 36, gap = 2, shift = false }

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function def(key) for _, d in ipairs(B.LIST) do if d.key == key then return d end end end

function B.Cfg()
    local a = acct()
    if type(a.actionbars) ~= "table" then a.actionbars = {} end
    local c = a.actionbars
    for k, v in pairs(DEF) do if type(c[k]) ~= type(v) then c[k] = v end end
    c.size = math.max(16, math.min(64, math.floor(c.size)))
    c.gap = math.max(0, math.min(16, math.floor(c.gap)))
    if type(c.bars) ~= "table" then c.bars = {} end
    for _, k in ipairs(B.KEYS) do if type(c.bars[k]) ~= "boolean" then c.bars[k] = (k == "main") end end
    return c
end
function B.On() return acct().bars_on == true end
function B.Active() return B.On() and not (ns.Swap and ns.Swap.UseBlizzard and ns.Swap.UseBlizzard(B.KEY)) end
function B.Pending() return B.pending == true end
local function wanted(key) return B.Active() and B.Cfg().bars[key] == true end

---------------------------------------------------------------- pure helpers
function B.Command(key, i) local d = def(key); return d and (d.cmd .. i) or nil end
function B.PageSlot(page, i) return (page - 1) * B.N + i end
-- stance / form / bonus-bar pages first, the plain page last; the shift page is optional
function B.PagingDriver(shift)
    if shift == nil then shift = B.Cfg().shift end
    return (shift and "[mod:shift] 2; " or "") .. "[vehicleui][possessbar] 12; [overridebar] 14; [bonusbar:5] 11; [bonusbar:4] 10; [bonusbar:3] 9; [bonusbar:2] 8; [bonusbar:1] 7; 1"
end
local MODS = { ALT = "A", CTRL = "C", SHIFT = "S", META = "M" }
local KEYS = { SPACE = "Sp", PAGEUP = "PU", PAGEDOWN = "PD", HOME = "Ho", END = "En", INSERT = "In", DELETE = "De", ESCAPE = "Es", TAB = "Tb",
    BACKSPACE = "BS", ENTER = "Ei", MOUSEWHEELUP = "WU", MOUSEWHEELDOWN = "WD", CAPSLOCK = "Cp" }
-- "ALT-CTRL-SHIFT-Q" -> "ACSQ", "BUTTON3" -> "M3", "NUMPAD7" -> "N7"
function B.Abbrev(k)
    if type(k) ~= "string" or k == "" then return "" end
    local mods, base = "", k
    while true do
        local m, rest = base:match("^(%u+)%-(.+)$")
        if not (m and MODS[m]) then break end
        mods, base = mods .. MODS[m], rest
    end
    local n = base:match("^BUTTON(%d+)$")
    if n then base = "M" .. n
    elseif base:match("^NUMPAD(.+)$") then base = "N" .. base:match("^NUMPAD(.+)$"):sub(1, 2)
    elseif KEYS[base] then base = KEYS[base]
    elseif #base > 3 then base = base:sub(1, 1) .. base:sub(2, 3):lower() end
    return mods .. base
end

---------------------------------------------------------------- one button
local function slotOf(b) local ok, a = pcall(b.GetAttribute, b, "action"); return ok and tonumber(a) or nil end

local function paintCooldown(b, slot)
    local cd = b.cooldown
    if not cd then return end
    local s, d, en = pc(_G.GetActionCooldown, slot)
    if s ~= nil and not secret(s) and not secret(d) then
        if type(_G.CooldownFrame_Set) == "function" then pc(_G.CooldownFrame_Set, cd, s, d, en)
        else pc(cd.SetCooldown, cd, s, d) end
    elseif s ~= nil then -- secret: the client's duration object goes straight to the cooldown widget
        local A = _G.C_ActionBar
        local dur = A and pc(A.GetActionCooldownDuration, slot)
        if dur ~= nil and cd.SetCooldownFromDurationObject then pc(cd.SetCooldownFromDurationObject, cd, dur) end
    end
end

function B.Update(b)
    local slot = slotOf(b)
    if not slot then return end
    local tex = pc(_G.GetActionTexture, slot)
    pcall(b.icon.SetTexture, b.icon, tex)
    b.icon:SetShown(tex ~= nil)
    -- tint: each value is compared only when plain; a secret one leaves that test out (never a branch on a secret)
    local col, grey = nil, false
    local inr = pc(_G.IsActionInRange, slot)
    local usable, nomana = pc(_G.IsUsableAction, slot)
    if not secret(inr) and inr == false then col = B.COL.range
    elseif not secret(nomana) and nomana == true then col = B.COL.mana
    elseif not secret(usable) and usable == false then col, grey = B.COL.unusable, true end
    col = col or { 1, 1, 1 }
    b.icon:SetVertexColor(col[1], col[2], col[3], 1)
    if b.icon.SetDesaturated then b.icon:SetDesaturated(grey) end
    paintCooldown(b, slot)
    local cmd = b.cmd
    b.hotkey:SetText(B.Abbrev(cmd and pc(_G.GetBindingKey, cmd)))
end
function B.UpdateAll()
    for _, b in ipairs(B.buttons) do if b:GetParent():IsShown() then pcall(B.Update, b) end end
end

---------------------------------------------------------------- build (out of combat only)
local function Th() return ns.Theme end
local PAGE_SNIPPET = [[
local p = tonumber(newstate) or 1
for i = 1, 12 do
    local b = self:GetFrameRef("b" .. i)
    if b then b:SetAttribute("action", (p - 1) * 12 + i) end
end]]

local function makeButton(bar, d, i)
    local size, gap = B.Cfg().size, B.Cfg().gap
    local b = _G.CreateFrame("CheckButton", "TorporSimBarsBtn_" .. d.key .. "_" .. i, bar, "SecureActionButtonTemplate")
    b:SetSize(size, size)
    b:SetPoint("TOPLEFT", bar, "TOPLEFT", (i - 1) * (size + gap), 0)
    b:SetAttribute("type", "action")
    b:SetAttribute("action", d.first + i - 1)
    if b.RegisterForClicks then pcall(b.RegisterForClicks, b, "AnyUp") end -- mouse-up only
    b.cmd = d.cmd .. i
    local bg = b:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetTexture((Th() and Th().WHITE8) or "Interface\\Buttons\\WHITE8X8")
    bg:SetVertexColor(0.08, 0.08, 0.10, 0.8)
    b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetPoint("TOPLEFT", 1, -1); b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    b.cooldown = _G.CreateFrame("Cooldown", nil, b)
    b.cooldown:SetAllPoints(b.icon)
    b.hotkey = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.hotkey:SetPoint("TOPRIGHT", -2, -2); b.hotkey:SetJustifyH("RIGHT"); b.hotkey:SetText("")
    if b.SetHighlightTexture then pcall(b.SetHighlightTexture, b, "Interface\\Buttons\\ButtonHilight-Square", "ADD") end
    B.buttons[#B.buttons + 1] = b
    return b
end

local function makeBar(d)
    local c = B.Cfg()
    local w = B.N * c.size + (B.N - 1) * c.gap
    local bar = _G.CreateFrame("Frame", "TorporSimBarsBar_" .. d.key, _G.UIParent, "SecureHandlerStateTemplate")
    bar:SetSize(w, c.size)
    bar:SetFrameStrata("MEDIUM")
    bar:SetPoint(d.spot[1], _G.UIParent, d.spot[1], d.spot[2], d.spot[3])
    bar.def = d
    bar.btn = {}
    for i = 1, B.N do
        bar.btn[i] = makeButton(bar, d, i)
        if d.key == "main" and bar.SetFrameRef then pcall(bar.SetFrameRef, bar, "b" .. i, bar.btn[i]) end
    end
    if d.key == "main" then -- paging: the state driver hands the page to the snippet, which re-points the 12 actions
        bar:SetAttribute("_onstate-page", PAGE_SNIPPET)
        if bar.HookScript then pcall(bar.HookScript, bar, "OnAttributeChanged", function() pcall(B.UpdateAll) end) end
    end
    bar:Hide()
    B.bars[d.key] = bar
    return bar
end

local function arrange()
    local A = ns.Arrange
    if not (A and A.parts and A.Attach) then return end
    local c = B.Cfg()
    for _, d in ipairs(B.LIST) do
        local k = "bars_" .. d.key
        if not A.parts[k] then
            A.parts[k] = { key = k, name = d.label, mod = "Bars", w = B.N * c.size + (B.N - 1) * c.gap, h = c.size, grow = "CENTER", secure = true,
                def = { d.spot[1], d.spot[1], d.spot[2], d.spot[3] } }
            A.ORDER[#A.ORDER + 1] = k
        end
        if B.bars[d.key] then pcall(A.Attach, k, B.bars[d.key]) end
    end
end

-- the leave-vehicle / dismount button lives inside Blizzard's main bar: while that is parked it sits on UIParent instead
-- (visibility stays Blizzard's own), and goes back into the bar when ours is off. Out of combat only (Apply is).
local LEAVE = { "MainMenuBarVehicleLeaveButton", "VehicleLeaveButton" }
function B.KeepLeaveButton(keep)
    for _, n in ipairs(LEAVE) do
        local f = _G[n]
        if type(f) == "table" and f.SetParent then
            if keep then
                if not B.leaveHome then B.leaveHome = {} end
                if B.leaveHome[n] == nil then B.leaveHome[n] = pc(f.GetParent, f) or false end
                local p = B.leaveHome[n]
                if p and p ~= _G.UIParent then pcall(f.SetParent, f, _G.UIParent) end
            elseif B.leaveHome and B.leaveHome[n] ~= nil then
                if B.leaveHome[n] then pcall(f.SetParent, f, B.leaveHome[n]) end
                B.leaveHome[n] = nil
            end
        end
    end
end

local function blizzFrame(d)
    for _, n in ipairs(d.blizz) do if type(_G[n]) == "table" then return _G[n] end end
end

-- the one place that touches secure frames or Blizzard's: out of combat; in combat one pass is queued for PLAYER_REGEN_ENABLED
function B.Apply()
    if combat() then B.pending = true; return false end
    B.pending = false
    local W = ns.Swap
    local built = false
    for _, d in ipairs(B.LIST) do
        local on = wanted(d.key)
        local bar = B.bars[d.key]
        if on and not bar and _G.CreateFrame then bar = makeBar(d); built = true end
        if on and bar then
            if not bar:IsShown() then bar:Show() end
            local f = blizzFrame(d)
            if f and W and W.Park then W.Park(f) end
        else
            if bar and bar:IsShown() then bar:Hide() end
            local f = blizzFrame(d)
            if f and W and W.Unpark then W.Unpark(f) end
        end
    end
    if built then arrange() end
    local main = B.bars.main
    if main and type(_G.RegisterStateDriver) == "function" then
        local d = B.PagingDriver()
        if main.driver ~= d then main.driver = d; pcall(_G.RegisterStateDriver, main, "page", d) end
    end
    B.KeepLeaveButton(wanted("main"))
    pcall(B.UpdateAll)
    if B.Paint then pcall(B.Paint) end
    return true
end

function B.SetOn(v)
    acct().bars_on = v and true or false
    B.Apply()
    return true
end
function B.SetBar(k, on)
    if not def(k) then return false end
    B.Cfg().bars[k] = on and true or false
    B.Apply()
    return true
end
-- n extra bars (0-4): the first n of b1..b4 on, the rest off
function B.SetCount(n)
    n = tonumber(n)
    if not n or n < 0 or n > #B.EXTRA then return false end
    n = math.floor(n)
    for i, k in ipairs(B.EXTRA) do B.Cfg().bars[k] = i <= n end
    B.Apply()
    return true
end
function B.SetShift(v)
    B.Cfg().shift = v and true or false
    B.Apply() -- re-registers the driver; in combat it waits for PLAYER_REGEN_ENABLED
    return true
end

---------------------------------------------------------------- events
local UPDATE = { ACTIONBAR_SLOT_CHANGED = true, ACTIONBAR_UPDATE_STATE = true, ACTIONBAR_UPDATE_USABLE = true, ACTIONBAR_UPDATE_COOLDOWN = true,
    UPDATE_BINDINGS = true, PLAYER_TARGET_CHANGED = true, UPDATE_BONUS_ACTIONBAR = true, UPDATE_SHAPESHIFT_FORM = true, ACTIONBAR_PAGE_CHANGED = true,
    SPELL_UPDATE_USABLE = true, SPELL_UPDATE_COOLDOWN = true, PLAYER_ENTERING_WORLD = true }
function B.OnEvent(e)
    if e == "ADDON_LOADED" then
        local a = acct()
        if a.bars_on == nil then a.bars_on = false end -- off by default, new installs too
    elseif e == "PLAYER_LOGIN" then if B.On() then B.Apply() end
    elseif e == "PLAYER_REGEN_ENABLED" then if B.pending then B.Apply() end
    elseif UPDATE[e] and next(B.bars) then pcall(B.UpdateAll) end
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        for e in pairs(UPDATE) do pcall(f.RegisterEvent, f, e) end
        local acc = 0
        f:SetScript("OnEvent", function(_, e) B.OnEvent(e) end)
        f:SetScript("OnUpdate", function(_, dt)
            acc = acc + (tonumber(dt) or 0)
            if acc < B.TICK then return end
            acc = 0
            if next(B.bars) and B.Active() then pcall(B.UpdateAll) end
        end)
        B.eventFrame = f
    end)
end
-- Settings > Windows "Use Blizzard's action bars": the same switch as Bags' (F306); no single Blizzard frame, we follow it ourselves
if ns.Swap and ns.Swap.Register then
    ns.Swap.Register(B.KEY, { label = "action bars", custom = function() B.Apply() end,
        tip = "Off: TorporSim's bars replace the ones you have chosen below (Settings > Frames > Action bars)." })
end

---------------------------------------------------------------- Settings > Frames > Action bars
local function check(parent, key, x, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptBars_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local t = cb.Text or _G["TorporSimOptBars_" .. key .. "Text"]
    if t then t:SetText(label) end
    cb.tooltipText = tip
    cb:SetChecked(get())
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
end
function B.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Action bars")
    local dy = y - 34
    local master = check(parent, "on", 16, dy, "TorporSim action bars (off by default)", B.On, function(v) B.SetOn(v) end,
        "Replaces Blizzard's main bar and the extra bars you pick below. Off gives Blizzard's bars back at once. Changes made in combat apply when it ends.")
    function B.Paint() master:SetChecked(B.On()) end
    dy = dy - 28
    for i, d in ipairs(B.LIST) do
        check(parent, d.key, 32, dy - (i - 1) * 26, d.label, function() return B.Cfg().bars[d.key] end, function(v) B.SetBar(d.key, v) end,
            "On: this bar is ours and Blizzard's is parked. Off: Blizzard's stays.")
    end
    dy = dy - #B.LIST * 26
    check(parent, "shift", 32, dy, "Main bar: second page while Shift is held", function() return B.Cfg().shift end, B.SetShift,
        "Stance and form pages always work; this adds a Shift page.")
    dy = dy - 30
    local Tm = Th()
    if Tm and Tm.Button then
        local mb = Tm.Button(parent, "Move action bars", 150, function() local A = ns.Arrange; if A and A.Enter then A.Enter() end end)
        mb:SetPoint("TOPLEFT", 32, dy)
        dy = dy - 32
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only, never a cast or a click
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("bars.status", { kind = "read", desc = "TorporSim action bars: on, in use now, a change waiting for combat to end, which bars, Shift page",
        returns = "{ on, active, pending, bars = { main, b1, b2, b3, b4 }, shift }",
        run = function()
            local c = B.Cfg()
            local bars = {}
            for _, k in ipairs(B.KEYS) do bars[k] = c.bars[k] end
            return { on = B.On(), active = B.Active(), pending = B.Pending(), bars = bars, shift = c.shift }
        end })
    Tools.Register("bars.set_on", { kind = "action", desc = "Turn TorporSim action bars on or off (off gives Blizzard's bars back at once)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return B.SetOn(a.on) end })
    Tools.Register("bars.set_count", { kind = "action", desc = "How many extra action bars TorporSim replaces (0 to 4: bottom left, bottom right, right, left)",
        args = { n = { type = "number", req = true, min = 0, max = 4 } }, run = function(a) return B.SetCount(a.n) end })
    Tools.Register("bars.set_bar", { kind = "action", desc = "Replace or leave one action bar (main, b1 bottom left, b2 bottom right, b3 right, b4 left)",
        args = { bar = { type = "enum", req = true, values = B.KEYS }, on = { type = "boolean", req = true } }, run = function(a) return B.SetBar(a.bar, a.on) end })
    Tools.Register("bars.unlock", { kind = "action", desc = "Open arrange mode to move the action bars",
        run = function() local A = ns.Arrange; local ok, why = A and A.Enter and A.Enter(); if not ok then error(why or "arrange mode missing", 0) end; return true end })
end

return B
