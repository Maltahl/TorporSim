-- TorporSim: gamepad navigation in our own windows (F218; spec naowh-core-small B). Under the gamepad interface style the D-pad moves
-- a focus ring over a window's controls, A selects, B backs out then closes, X flips a switch, LB/RB change tabs, and a legend at the
-- lower left names the buttons. Armed once at login (decided from the interface style, kept for the session). Our window takes the
-- pad only while it is the newest thing open: a game popup opened later (ready check, invite) gets every button. Everything unknown
-- is guarded and probed in game (see docs/evidence/4.20/gamepad-navigation-in-ou.md).
-- Never called: SetGamePadCursorControl, gamepad override bindings (protected; our taint would block the game's own pad navigation).
-- Never touched: any Blizzard frame. In combat nothing here changes (SetPropagateKeyboardInput is protected): the pad goes back on
-- the first combat event and is taken again after it.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = { wins = {}, order = {} }
ns.Pad = P

-- the buttons as the client names them in a binding-style event (unknown-probe; A, B, X, left/right shoulder, D-pad)
P.B = { A = "PAD1", B = "PAD2", X = "PAD3", UP = "PADDUP", DOWN = "PADDDOWN", LEFT = "PADDLEFT", RIGHT = "PADDRIGHT", LB = "PADLSHOULDER", RB = "PADRSHOULDER" }
local DIR = { PADDUP = "UP", PADDDOWN = "DOWN", PADDLEFT = "LEFT", PADDRIGHT = "RIGHT" }
local LEGEND = "A Select   B Back   X Switch   LB/RB Tabs"

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.pad) ~= "table" then _G.TorporSimDB.pad = {} end
    return _G.TorporSimDB.pad
end
local function legendOn() return db().legend ~= false end
function P.say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end

-- the interface style, read once (Gamepad = 1, as Consent.PadActive and Marks read it)
local function readStyle()
    local S = _G.C_InputInterfaceStyle
    if type(S) == "table" and type(S.GetCurrentStyle) == "function" then
        local ok, st = pcall(S.GetCurrentStyle)
        if ok and type(st) == "number" then return st == 1 end
    end
    local c = _G.GetCVar
    if type(c) == "function" then local ok, v = pcall(c, "GamePadEnable"); if ok and (v == "1" or v == 1) then return true end end
    return false
end
function P.Init() P.armed = readStyle() end
function P.Armed() return P.armed == true end

-- the game's pad binding stack depth when it exposes one (unknown-probe); else how many game popups are showing. A window records the
-- depth at open: while something newer is on top, every button passes through.
function P.depthFn()
    local G = _G.C_GamePad
    if type(G) == "table" and type(G.GetBindingStackDepth) == "function" then
        local ok, n = pcall(G.GetBindingStackDepth)
        if ok and type(n) == "number" then return n end
    end
    local n = 0
    for i = 1, 4 do
        local f = _G["StaticPopup" .. i]
        if type(f) == "table" and type(f.IsShown) == "function" then local ok, v = pcall(f.IsShown, f); if ok and v then n = n + 1 end end
    end
    return n
end
local function depth() local ok, n = pcall(P.depthFn); return ok and tonumber(n) or 0 end

---------------------------------------------------------------- targets
local KIND = { Button = "button", CheckButton = "check", Slider = "slider" }
local function kindOf(f)
    if type(f.GetObjectType) ~= "function" then return nil end
    local ok, t = pcall(f.GetObjectType, f)
    return ok and KIND[t] or nil
end
local function call(f, m, ...) local fn = f[m]; if type(fn) ~= "function" then return nil end local ok, a, b = pcall(fn, f, ...); if ok then return a, b end end
-- visible, mouse-enabled, not secure/protected (a Click() on a secure button from our code would run tainted)
local function usable(f)
    if f.padRing or f.padSkip then return false end
    if call(f, "IsVisible") == false or call(f, "IsMouseEnabled") == false then return false end
    if call(f, "IsProtected") == true then return false end
    return true
end
local function walk(f, out, n)
    if n > 12 or type(f.GetChildren) ~= "function" then return end
    local ok, kids = pcall(function() return { f:GetChildren() } end)
    if not ok then return end
    for _, c in ipairs(kids) do
        if type(c) == "table" then
            local k = kindOf(c)
            if k and usable(c) then out[#out + 1] = c end
            if call(c, "IsVisible") ~= false then walk(c, out, n + 1) end
        end
    end
end
function P.Targets(win)
    local out = {}
    walk(win, out, 0)
    return out
end

local function center(f) local x, y = call(f, "GetCenter"); return tonumber(x), tonumber(y) end
-- the nearest control in a direction; the current column/row first (a small cross-axis offset), a jump to another line second
local function pick(cur, list, dir)
    local cx, cy = center(cur)
    if not cx then return nil end
    local best, bestScore
    for _, f in ipairs(list) do
        if f ~= cur then
            local x, y = center(f)
            if x then
                local along, across
                if dir == "UP" then along, across = y - cy, x - cx elseif dir == "DOWN" then along, across = cy - y, x - cx
                elseif dir == "LEFT" then along, across = cx - x, y - cy else along, across = x - cx, y - cy end
                if along > 0 then
                    across = math.abs(across)
                    local score = along + across * 3 + (across > 12 and 10000 or 0) -- another line costs more than any in-line step
                    if not bestScore or score < bestScore then best, bestScore = f, score end
                end
            end
        end
    end
    return best
end

---------------------------------------------------------------- focus ring and legend (cosmetic; never fatal)
local function ring(win)
    local s = P.wins[win]
    if s.ring == nil then
        s.ring = false
        local cf = _G.CreateFrame
        if type(cf) == "function" then
            local ok, r = pcall(cf, "Frame", nil, win)
            if ok and type(r) == "table" then
                r.padRing = true
                pcall(function() r:EnableMouse(false); r:SetFrameStrata("TOOLTIP"); r:Hide() end)
                local ok2, t = pcall(function() local x = r:CreateTexture(nil, "OVERLAY"); x:SetColorTexture(0.94, 0.72, 0.22, 0.35); x:SetAllPoints(r); return x end)
                s.ring = r
            end
        end
    end
    return s.ring
end
local function showFocus(win)
    local s = P.wins[win]
    local r = ring(win)
    if not r then return end
    if not s.focus then pcall(r.Hide, r) return end
    pcall(function() r:ClearAllPoints(); r:SetAllPoints(s.focus); r:Show() end)
end
local function setFocus(win, f) P.wins[win].focus = f; P.wins[win].adjust = false; showFocus(win) end
function P.Focus(win) local s = P.wins[win]; return s and s.focus end
function P.Adjusting(win) local s = P.wins[win]; return s ~= nil and s.adjust == true end

local function legend(win)
    local s = P.wins[win]
    if s.legend == nil then
        s.legend = false
        pcall(function()
            local fs = win:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            fs:SetPoint("BOTTOMLEFT", 8, 6); fs:SetText(LEGEND); s.legend = fs
        end)
    end
    if s.legend then pcall(function() if legendOn() then s.legend:Show() else s.legend:Hide() end end) end
end

---------------------------------------------------------------- the buttons
local function startFocus(win, o)
    local list = P.Targets(win)
    for _, f in ipairs(list) do if f.padCancel then return f end end -- our confirm dialogs start on Cancel/No
    if o.first and usable(o.first) then return o.first end
    return list[1]
end
local function close(win, o)
    if o.close then pcall(o.close) else pcall(win.Hide, win) end
end
local function adjust(s, dir)
    local f = s.focus
    local v, step = call(f, "GetValue"), call(f, "GetValueStep") or 1
    local lo, hi = call(f, "GetMinMaxValues")
    if not v then return end
    step = (tonumber(step) and step > 0) and step or 1
    v = v + (dir == "RIGHT" and step or -step)
    if lo and v < lo then v = lo end
    if hi and v > hi then v = hi end
    pcall(f.SetValue, f, v)
end

-- one button for one window -> true when it was ours (consumed)
function P.Press(win, button)
    local s = P.wins[win]
    if not (P.armed and s) or combat() then return false end
    if call(win, "IsShown") == false then return false end
    if depth() > s.depth then return false end -- a newer game popup owns the pad
    local o = s.opts
    local dir = DIR[button]
    if not s.focus or (call(s.focus, "IsVisible") == false) then s.focus = startFocus(win, o); s.adjust = false; showFocus(win) end
    local f = s.focus
    if dir then
        if s.adjust and f then
            if dir == "LEFT" or dir == "RIGHT" then adjust(s, dir) end
            return true
        end
        if not f then return true end
        local n = pick(f, P.Targets(win), dir)
        if n then setFocus(win, n) end
        return true
    elseif button == P.B.A then
        if not f then return true end
        if s.adjust then s.adjust = false; return true end
        if kindOf(f) == "slider" then s.adjust = true; return true end
        s.lastByA = f
        pcall(f.Click, f)
        return true
    elseif button == P.B.B then
        if s.adjust then s.adjust = false; return true end
        if o.back and o.back() then return true end
        if o.sidebar and o.sidebar() then return true end
        close(win, o)
        return true
    elseif button == P.B.X then
        if f and kindOf(f) == "check" then pcall(f.Click, f) end
        return true
    elseif button == P.B.LB or button == P.B.RB then
        if o.tab then pcall(o.tab, button == P.B.RB and 1 or -1) end
        return true
    end
    return false
end

-- the handler on the window: a consumed button keeps the game from also acting on it (propagation off for one frame, as Escape does)
local function onButton(win, button)
    local ok, mine = pcall(P.Press, win, button)
    if ok and mine and not combat() and type(win.SetPropagateKeyboardInput) == "function" then
        pcall(win.SetPropagateKeyboardInput, win, false)
        local st = P.wins[win]
        if st then st.held = true end
        local C = _G.C_Timer
        local function back()
            if not combat() then
                pcall(win.SetPropagateKeyboardInput, win, true)
                if st then st.held = false end
            end
        end
        if C and C.After then C.After(0, back) else back() end
    end
end

-- opts: first (the control to start on), back() -> true when it closed a submenu, sidebar() -> true when it moved from page to
-- sidebar, tab(+1/-1), close(). A window already attached is kept (one shell per window). -> true when armed
function P.Attach(win, opts)
    if not P.armed or type(win) ~= "table" then return false end
    if P.wins[win] then P.wins[win].opts = opts or {}; return true end
    P.wins[win] = { opts = opts or {}, depth = depth() }
    P.order[#P.order + 1] = win
    local s = P.wins[win]
    local function arm()
        if combat() then return end
        if s.held then pcall(win.SetPropagateKeyboardInput, win, true); s.held = false end
        s.depth = depth()
        s.focus = nil
        pcall(win.EnableGamePadButton, win, true)
        s.focus = startFocus(win, s.opts); showFocus(win); legend(win)
    end
    s.arm = arm
    if type(win.SetScript) == "function" then pcall(win.SetScript, win, "OnGamePadButtonDown", onButton) end
    if type(win.HookScript) == "function" then pcall(win.HookScript, win, "OnShow", arm) end
    arm()
    return true
end
function P.Detach(win) P.wins[win] = nil end

-- combat: give the pad back on the first event, take it again after (our frames only; nothing protected)
function P.OnCombat(on)
    for _, win in ipairs(P.order) do
        local s = P.wins[win]
        if s then
            if on then pcall(win.EnableGamePadButton, win, false)
            elseif call(win, "IsShown") ~= false then s.arm() end
        end
    end
end

-- a feature that opens Blizzard panels from our code (world map, game menu entries, bag hooks) stands down under the gamepad style:
-- those calls end in protected code and block the pad bindings until reload. -> true when the caller should skip, after a chat hint
function P.StandDown(what)
    if not P.armed then return false end
    P.say("A controller is active: open the " .. tostring(what) .. " with its own button instead.")
    return true
end
-- where a right-click menu opens: under the focus when A opened it, else nil (the cursor)
function P.MenuAnchor(win)
    local s = P.wins[win]
    return s and s.lastByA or nil
end

---------------------------------------------------------------- events, tools
local fr = type(_G.CreateFrame) == "function" and select(2, pcall(_G.CreateFrame, "Frame")) or nil
if type(fr) == "table" and type(fr.RegisterEvent) == "function" then
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e)
        if e == "PLAYER_LOGIN" then P.Init() elseif e == "PLAYER_REGEN_DISABLED" then P.OnCombat(true) else P.OnCombat(false) end
    end)
end

if ns.Tools and ns.Tools.Register then
    local R = ns.Tools.Register
    R("pad.status", { kind = "read", desc = "Whether gamepad navigation is on (controller style at login) and how many windows use it",
        returns = "{ armed, windows, legend }", run = function()
            local n = 0
            for _ in pairs(P.wins) do n = n + 1 end
            return { armed = P.Armed(), windows = n, legend = legendOn() }
        end })
    R("pad.legend", { kind = "action", desc = "Show or hide the button legend at the lower left of our windows (controller players)",
        args = { on = { type = "boolean", req = true } }, returns = "true",
        run = function(a)
            db().legend = a.on and true or false
            for win in pairs(P.wins) do legend(win) end
            return true
        end })
end

return P
