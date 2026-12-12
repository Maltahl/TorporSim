-- F221: our own Escape handler instead of UISpecialFrames (inserting a named addon frame there taints CloseAllWindows).
-- Out of combat the window takes the keyboard with propagation on and eats only Escape; in combat nothing changes.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim"

function T.test_no_uispecialframes_inserts()
    local p = io.popen('ls "' .. DIR .. '"/*.lua')
    local bad = {}
    for f in p:lines() do
        local h = io.open(f); local s = h:read("*a"); h:close()
        local ln = 0
        for line in (s .. "\n"):gmatch("(.-)\n") do
            ln = ln + 1
            if line:gsub("%-%-.*$", ""):find("UISpecialFrames", 1, true) then bad[#bad + 1] = f:match("[^/]*$") .. ":" .. ln end
        end
    end
    p:close()
    eq(#bad, 0, "UISpecialFrames used at " .. table.concat(bad, ", "))
end

local function frame()
    local f = { shown = true, prop = nil, kbd = nil, scripts = {} }
    function f:EnableKeyboard(v) self.kbd = v end
    function f:SetPropagateKeyboardInput(v) if Mock.combat then error("protected in combat") end; self.prop = v end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:GetScript(n) return self.scripts[n] end
    function f:HookScript(n, fn) local old = self.scripts[n]; self.scripts[n] = function(...) if old then old(...) end; fn(...) end end
    function f:Hide() self.shown = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
    function f:IsShown() return self.shown end
    return f
end

function T.test_escape_closes_out_of_combat()
    Mock.reset(); _G.InCombatLockdown = function() return Mock.combat end; local ns = Mock.load("Theme")
    local f = frame()
    ns.Theme.EscClose(f)
    eq(f.kbd, true); eq(f.prop, true, "every other key goes on to the game")
    f.scripts.OnKeyDown(f, "W")
    eq(f.shown, true); eq(f.prop, true)
    f.scripts.OnKeyDown(f, "ESCAPE")
    eq(f.shown, false, "Escape closes")
    eq(f.prop, false, "the client reads the flag after OnKeyDown: Escape must not go on to the game menu")
end

function T.test_propagation_back_on_next_frame()
    Mock.reset(); _G.InCombatLockdown = function() return Mock.combat end; local ns = Mock.load("Theme")
    local queued
    _G.C_Timer = { After = function(_, fn) queued = fn end }
    local f = frame()
    ns.Theme.EscClose(f)
    f.scripts.OnKeyDown(f, "ESCAPE")
    eq(f.prop, false)
    assert(queued, "a next-frame reset is queued"); queued()
    eq(f.prop, true, "propagation back on a frame later")
    _G.C_Timer = nil
end

function T.test_combat_no_keyboard_taken()
    Mock.reset(); _G.InCombatLockdown = function() return Mock.combat end; local ns = Mock.load("Theme")
    local f = frame()
    ns.Theme.EscClose(f)
    Mock.combat = true
    f.scripts.OnKeyDown(f, "ESCAPE") -- would error if it touched the protected call
    eq(f.shown, true, "in combat Escape goes to the game; the close button closes")
    Mock.combat = false
end

return T
