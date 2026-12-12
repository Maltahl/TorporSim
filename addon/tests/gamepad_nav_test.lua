-- F218: gamepad navigation in our windows (spec naowh-core-small B). Fake frames; the pad buttons are fed to Pad.Press.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function new(kind, x, y, over)
    local f = { kind = kind, x = x, y = y, shown = true, mouse = true, clicks = 0, kids = {}, scripts = {} }
    function f:GetObjectType() return self.kind end
    function f:IsVisible() return self.shown end
    function f:IsShown() return self.shown end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsMouseEnabled() return self.mouse end
    function f:IsProtected() return self.secure == true end
    function f:GetCenter() return self.x, self.y end
    function f:GetChildren() return unpack(self.kids) end
    function f:Click() self.clicks = self.clicks + 1 end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:GetScript(n) return self.scripts[n] end
    function f:EnableGamePadButton(v) self.padOn = v end
    function f:SetPropagateKeyboardInput(v) if Mock.combat then error("protected in combat") end; self.prop = v end
    if kind == "Slider" then
        f.val = 5
        function f:GetValue() return self.val end
        function f:SetValue(v) self.val = v end
        function f:GetValueStep() return 1 end
        function f:GetMinMaxValues() return 0, 10 end
    end
    for k, v in pairs(over or {}) do f[k] = v end
    return f
end
local function add(win, c) win.kids[#win.kids + 1] = c; return c end

local function setup(style)
    Mock.reset()
    _G.InCombatLockdown = function() return Mock.combat end
    _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return style end }
    _G.C_Timer = { After = function(_, fn) fn() end }
    local ns = Mock.load("Json", "Tools", "Pad")
    ns.Pad.Init()
    return ns, ns.Pad
end

function T.test_not_armed_without_gamepad_style()
    local ns, P = setup(0)
    local w = new("Frame", 0, 0)
    eq(P.Armed(), false)
    eq(P.Attach(w, {}), false)
    eq(w.padOn, nil, "the pad is not taken under the mouse style")
    eq(P.Press(w, "PADDDOWN"), false)
    -- decided once at login: a later style change does not arm it
    _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 1 end }
    eq(P.Armed(), false)
    _G.C_InputInterfaceStyle = nil
end

function T.test_dpad_stays_in_column()
    local ns, P = setup(1)
    local w = new("Frame", 0, 0)
    local a = add(w, new("Button", 0, 100)) -- column 0
    local b = add(w, new("Button", 0, 60))
    local c = add(w, new("Button", 100, 62)) -- slightly nearer the row of b but another column
    eq(P.Attach(w, { first = a }), true)
    eq(P.Focus(w), a)
    P.Press(w, "PADDDOWN"); eq(P.Focus(w), b, "down keeps to the column")
    P.Press(w, "PADDRIGHT"); eq(P.Focus(w), c, "right jumps to the next column")
    P.Press(w, "PADDLEFT"); eq(P.Focus(w), b, "left back to the nearest in that row")
    P.Press(w, "PADDUP"); eq(P.Focus(w), a)
    P.Press(w, "PADDUP"); eq(P.Focus(w), a, "nothing above: stays")
end

function T.test_slider_needs_a_to_adjust()
    local ns, P = setup(1)
    local w = new("Frame", 0, 0)
    local s = add(w, new("Slider", 0, 100))
    local b = add(w, new("Button", 0, 60))
    P.Attach(w, { first = b })
    P.Press(w, "PADDUP")
    eq(P.Focus(w), s)
    P.Press(w, "PADDRIGHT")
    eq(s.val, 5, "passing over a slider changes nothing")
    P.Press(w, "PAD1"); eq(P.Adjusting(w), true)
    P.Press(w, "PADDRIGHT"); eq(s.val, 6)
    P.Press(w, "PADDLEFT"); P.Press(w, "PADDLEFT"); eq(s.val, 4)
    P.Press(w, "PADDDOWN"); eq(P.Focus(w), s, "in adjust mode the stick does not leave")
    P.Press(w, "PAD2"); eq(P.Adjusting(w), false, "B leaves adjust mode")
    eq(w.shown, true, "and does not close the window")
    P.Press(w, "PAD1"); P.Press(w, "PAD1"); eq(P.Adjusting(w), false, "A again leaves it")
end

function T.test_b_walks_back_then_closes()
    local ns, P = setup(1)
    local w = new("Frame", 0, 0)
    local b = add(w, new("Button", 0, 60))
    local sub, side = true, 0
    P.Attach(w, { first = b, back = function() if sub then sub = false; return true end end, sidebar = function() side = side + 1; return side == 1 end })
    P.Press(w, "PAD2"); eq(sub, false, "submenu first"); eq(w.shown, true)
    P.Press(w, "PAD2"); eq(side, 1, "page to the sidebar"); eq(w.shown, true)
    P.Press(w, "PAD2"); eq(w.shown, false, "then it closes")
end

function T.test_disabled_and_secure_skipped()
    local ns, P = setup(1)
    local w = new("Frame", 0, 0)
    local a = add(w, new("Button", 0, 100))
    add(w, new("Button", 0, 80, { mouse = false }))
    add(w, new("Button", 0, 60, { secure = true }))
    add(w, new("Button", 0, 40, { shown = false }))
    local nested = new("Frame", 0, 0, { x = 0, y = 20 })
    add(w, nested)
    local d = add(nested, new("Button", 0, 20))
    P.Attach(w, { first = a })
    local t = P.Targets(w)
    eq(#t, 2, "only the plain visible mouse-enabled controls (a nested one counts)")
    P.Press(w, "PADDDOWN"); eq(P.Focus(w), d)
    local sec = w.kids[3]; P.Press(w, "PAD1"); eq(sec.clicks, 0); eq(d.clicks, 1)
end

function T.test_confirm_focus_starts_on_cancel()
    local ns, P = setup(1)
    local dlg = new("Frame", 0, 0)
    local yes = add(dlg, new("Button", -50, 0))
    local no = add(dlg, new("Button", 50, 0, { padCancel = true }))
    P.Attach(dlg, {})
    eq(P.Focus(dlg), no, "starts on Cancel/No")
    P.Press(dlg, "PAD1"); eq(no.clicks, 1); eq(yes.clicks, 0, "A on a fresh dialog never confirms")
end

function T.test_newer_game_popup_gets_buttons()
    local ns, P = setup(1)
    local depth = 1
    P.depthFn = function() return depth end
    local w = new("Frame", 0, 0)
    local b = add(w, new("Button", 0, 0))
    P.Attach(w, { first = b })
    depth = 2 -- a ready check opened on top
    eq(P.Press(w, "PAD1"), false, "passed through"); eq(b.clicks, 0)
    eq(P.Press(w, "PAD2"), false); eq(w.shown, true)
    depth = 1
    eq(P.Press(w, "PAD1"), true); eq(b.clicks, 1)
end

function T.test_combat_hands_pad_back()
    local ns, P = setup(1)
    local w = new("Frame", 0, 0)
    local b = add(w, new("Button", 0, 0))
    P.Attach(w, { first = b })
    eq(w.padOn, true)
    Mock.combat = true
    P.OnCombat(true)
    eq(w.padOn, false, "the pad goes back to the game on the first combat event")
    eq(P.Press(w, "PAD1"), false); eq(b.clicks, 0)
    eq(w.prop, nil, "SetPropagateKeyboardInput is never called in combat")
    Mock.combat = false
    P.OnCombat(false)
    eq(w.padOn, true, "armed again after combat")
end

function T.test_x_flips_a_switch_and_shoulders_change_tabs()
    local ns, P = setup(1)
    local w = new("Frame", 0, 0)
    local ck = add(w, new("CheckButton", 0, 0))
    local tab = 0
    P.Attach(w, { first = ck, tab = function(d) tab = tab + d end })
    P.Press(w, "PAD3"); eq(ck.clicks, 1)
    P.Press(w, "PADRSHOULDER"); P.Press(w, "PADRSHOULDER"); P.Press(w, "PADLSHOULDER"); eq(tab, 1)
end

function T.test_stand_down_blizzard_panel_calls()
    local ns, P = setup(1)
    local said
    P.say = function(m) said = m end
    eq(P.StandDown("map"), true); assert(said and said:find("map"), "a chat hint")
    local ns2, P2 = setup(0)
    eq(P2.StandDown("map"), false, "mouse style: nothing stands down")
end

function T.test_john_tools_registered()
    local ns, P = setup(1)
    local r = ns.Tools.Call("pad.status", {})
    assert(r.ok, tostring(r.err)); eq(r.r.armed, true)
    eq(ns.Tools.reg["pad.legend"].kind, "action")
end

-- never leak the fake style/timer into the next test file (guildprices reads the style)
for name, fn in pairs(T) do
    T[name] = function()
        local ok, err = pcall(fn)
        _G.C_InputInterfaceStyle, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
        if not ok then error(err, 0) end
    end
end

-- review: combat starting between the press and the restore must not leave propagation off
function T.test_propagation_restored_after_combat_between_press_and_timer()
    local ns, P = setup(1)
    local q = {}
    _G.C_Timer = { After = function(_, fn) q[#q + 1] = fn end }
    local w = new("Frame", 0, 0)
    local b = add(w, new("Button", 0, 0))
    P.Attach(w, { first = b })
    w.scripts.OnGamePadButtonDown(w, "PAD1")
    eq(w.prop, false, "off for the frame")
    Mock.combat = true
    for _, fn in ipairs(q) do fn() end
    Mock.combat = false
    P.OnCombat(false)
    eq(w.prop, true, "restored once combat is over")
end

return T
