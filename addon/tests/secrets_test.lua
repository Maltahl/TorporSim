-- Secrets.lua (F295, spec naowh-secret-readers.md s10): the secret-value readers against a fake widget layer that lays a hidden
-- StatusBar out from the real number behind a secret, and hit-tests IsMouseOver the way the client does.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local SEC = {} -- secret wrapper metatable: the fake client sees v, addon code cannot
local function secret(v) return setmetatable({ v = v }, SEC) end
local function real(v) if getmetatable(v) == SEC then return v.v end return v end
local BOTTOM, CURSOR_Y, SCALE = 100, 500, 1
local fake -- per test: { calls, mouse, present = { [unit..key] = bool }, hitSecret, frameFail }

local function region()
    local r = { pts = {} }
    function r:SetPoint(p, rel, rp, x, y) self.pts[p] = { rel = rel, rp = rp or p, x = x, y = y } end
    function r:ClearAllPoints() self.pts = {} end
    for _, m in ipairs({ "SetSize", "SetWidth", "SetHeight", "Hide", "Show", "SetAlpha", "EnableMouse", "SetOrientation", "SetStatusBarTexture",
        "SetMouseClickEnabled", "SetMouseMotionEnabled", "SetUnit", "SetEnabled", "SetFrameStrata" }) do r[m] = function(self, ...) self["_" .. m] = { ... } end end
    return r
end
local function newBar()
    local b = region()
    b.min, b.max = 0, 1
    function b:SetMinMaxValues(a, c) self.min, self.max = real(a), real(c) end
    function b:SetValue(v) fake.calls = fake.calls + 1; self.val = real(v); self.secretVal = getmetatable(v) == SEC end
    function b:GetBottom() return BOTTOM end
    b.H = 200
    function b:SetHeight(h) self.H = h end
    local tex = region()
    function tex:GetTop()
        local f = (b.val - b.min) / (b.max - b.min)
        if fake.frozen then f = 0.5 end
        return BOTTOM + b.H * math.max(0, math.min(1, f))
    end
    function b:GetStatusBarTexture() return tex end
    b.tex = tex
    return b
end
local function newProbe()
    local p = region()
    function p:IsMouseOver(top, bottom, left, right)
        fake.calls = fake.calls + 1; fake.hits = fake.hits + 1
        if fake.hitSecret then return Mock.SECRET end
        if fake.always ~= nil then return fake.always end
        local topPt = self.pts.TOP
        local probeTop = topPt.rel:GetTop()
        return CURSOR_Y <= probeTop + top and CURSOR_Y >= BOTTOM + (bottom or 0)
    end
    function p:GetHeight()
        local t = self.pts.TOP
        local h = t.rel:GetTop() - BOTTOM
        if fake.geometryLeaks then return h end
        return Mock.SECRET
    end
    return p
end
local function newContainer()
    local c = region()
    c.groups = {}
    function c:AddAuraGroup(key, opts) self.groups[#self.groups + 1] = { key = key, opts = opts } end
    function c:SetUnit(u) self.unit = u end
    function c:IsMouseOver()
        fake.calls = fake.calls + 1
        local g = self.groups[1]
        return fake.present[tostring(self.unit) .. ":" .. tostring(g and g.key)] and true or false
    end
    return c
end

local function setup(over)
    Mock.reset()
    fake = { calls = 0, hits = 0, present = {} }
    local clock = 0
    _G.GetTime = function() return clock end
    _G.InCombatLockdown = function() return false end
    _G.issecretvalue = function(v) return getmetatable(v) == SEC or rawequal(v, Mock.SECRET) end
    _G.UIParent = region(); _G.UIParent.GetEffectiveScale = function() return SCALE end
    _G.GetCursorPosition = function() return 300, CURSOR_Y * SCALE end
    _G.C_AddOns = { LoadAddOn = function() return true end }
    _G.C_Timer = { After = function(_, fn) fn() end }
    _G.CreateFrame = function(kind, _, _, template)
        if kind == "StatusBar" then return newBar() end
        if kind == "AuraContainer" then
            if fake.frameFail then error("unknown frame type") end
            assert(template == "CustomAuraContainerTemplate", "the game's own aura container template")
            return newContainer()
        end
        local f = newProbe()
        function f:RegisterEvent() end
        function f:SetScript(n, fn) self[n] = fn end
        return f
    end
    _G.C_CurveUtil = { EvaluateColorValueFromBoolean = function(flag, a, b)
        local fl = real(flag)
        local r = fl and real(a) or real(b)
        if fake.coarse then r = r + 0.01 end
        if getmetatable(flag) == SEC and fake.selectSecret then return secret(r) end
        return r
    end }
    for k, v in pairs(over or {}) do fake[k] = v end
    local ns = Mock.load("Secrets")
    return ns.Secrets, function(t) clock = t end
end
local function near(a, b, eps, m) if not (a and math.abs(a - b) <= eps) then error((m or "") .. " got " .. tostring(a) .. " want " .. b .. " +- " .. eps, 2) end end

function T.test_plain_value_skips_readers()
    local S = setup()
    S.spotEvery = 0 -- no spot checks in this test
    assert(S.AtLeast(0.4, 0.35, 0, 1) == true and S.AtLeast(0.4, 0.45, 0, 1) == false)
    assert(S.Number(0.61, 0, 1, 0.01) == 0.61)
    assert(fake.calls == 0, "a plain number makes zero widget calls, got " .. fake.calls)
end

function T.test_compare_true_false_around_value()
    local S = setup()
    assert(S.AtLeast(secret(0.40), 0.35, 0, 1) == true)
    assert(S.AtLeast(secret(0.40), 0.45, 0, 1) == false)
end

function T.test_number_bisect_one_percent()
    local S = setup()
    local v = S.Number(secret(0.613), 0, 1, 0.01)
    near(v, 0.61, 0.01)
    assert(fake.hits <= 8, "within 8 steps, took " .. fake.hits)
end

function T.test_decade_bracket_large_value()
    local S = setup()
    local v = S.Large(secret(48210), 0.01)
    near(v, 48210, 482.1)
    assert(fake.hits <= 24, "one call stays under the 24-step cap, took " .. fake.hits)
end

function T.test_presence_sensor_true_when_laid_out()
    local S = setup()
    fake.present["raid3:pi"] = true
    assert(S.HasAura("raid3", "pi", { 10060 }) == true)
    fake.present["raid3:pi"] = false
    assert(S.HasAura("raid3", "pi", { 10060 }) == false)
end

function T.test_presence_sensor_built_once_out_of_combat()
    local S = setup()
    local made = 0
    local cf = _G.CreateFrame
    _G.CreateFrame = function(k, ...) if k == "AuraContainer" then made = made + 1 end return cf(k, ...) end
    S.HasAura("party1", "kings", { 25898 }); S.HasAura("party1", "kings", { 25898 })
    assert(made == 1, "pooled per unit and set")
    _G.InCombatLockdown = function() return true end
    assert(S.HasAura("party2", "kings", { 25898 }) == nil, "no new sensor in combat")
    assert(made == 1)
end

function T.test_select_exact_bytes()
    local S = setup()
    local st = S.SelfTestSelect()
    assert(st == "exact", "state " .. tostring(st))
    assert(S.Select(secret(true), 3, 4) == 3, "plain answer through the fake select")
end

function T.test_select_hidden_and_coarse()
    local S = setup({ selectSecret = true })
    S.selfTestFlag = secret(true) -- only a secret flag (combat) makes the select's result secret
    assert(S.SelfTestSelect() == "hidden")
    local S2 = setup({ coarse = true })
    assert(S2.SelfTestSelect() == "coarse")
    assert(S2.Select(secret(true), 1, 0) == nil, "coarse select is off for equality")
end

function T.test_probe_fail_turns_reader_off()
    local S = setup({ always = true })
    local r = S.Probe()
    assert(r.compare.state == "fail", "compare " .. tostring(r.compare.state))
    assert(S.AtLeast(secret(0.4), 0.45, 0, 1) == nil, "callers get nil")
    assert(S.Number(secret(0.4), 0, 1, 0.01) == nil)
    assert(_G.TorporSimDB.secret_readers.last_probe.compare.state == "fail")
end

function T.test_probe_pass_records_build()
    local S = setup()
    fake.present["player:probe"] = nil
    local r = S.Probe()
    assert(r.compare.state == "pass" and r.number.state == "pass", tostring(r.compare.reason))
    assert(r.select.state == "pass")
    assert(_G.TorporSimDB.secret_readers.last_probe.build == "69913")
end

function T.test_ismouseover_secret_marks_hidden()
    local S = setup({ hitSecret = true })
    local ok, v = pcall(S.AtLeast, secret(0.4), 0.35, 0, 1)
    assert(ok and v == nil, "nil, no error")
    assert(S.State("compare") == "hidden")
end

function T.test_spot_check_drift_disables()
    local S = setup({ frozen = true }) -- layout of a secret-driven bar froze at half: plain reads disagree
    S.spotEvery = 1
    for _, v in ipairs({ 0.1, 0.2, 0.3 }) do assert(S.AtLeast(v, v + 0.05, 0, 1) == false) end
    assert(S.State("compare") == "off", tostring(S.State("compare")))
    assert(_G.TorporSimDB.secret_readers.last_probe.compare.reason == "drift")
    assert(S.AtLeast(secret(0.4), 0.3, 0, 1) == nil)
end

function T.test_toggle_off_returns_nil()
    local S = setup()
    S.SetOn("compare", false)
    assert(S.AtLeast(secret(0.4), 0.3, 0, 1) == nil)
    assert(S.Number(secret(0.4), 0, 1, 0.01) ~= nil, "number search has its own switch")
    S.SetOn("number", false)
    assert(S.Number(secret(0.4), 0, 1, 0.01) == nil)
    S.SetOn(nil, false) -- the master switch
    fake.present["party1:x"] = true
    assert(S.HasAura("party1", "x", { 1 }) == nil)
end

function T.test_step_cap_per_frame()
    local S = setup()
    S.CALL_CAP = 1000
    local n = 0
    for _ = 1, 200 do if S.AtLeast(secret(0.5), 0.4, 0, 1) ~= nil then n = n + 1 end end
    assert(n == 200)
    assert(S.AtLeast(secret(0.5), 0.4, 0, 1) == nil, "the 201st step in a frame returns nil")
end

function T.test_scale_secret_returns_nil()
    local S = setup()
    _G.UIParent.GetEffectiveScale = function() return Mock.SECRET end
    assert(S.AtLeast(secret(0.4), 0.3, 0, 1) == nil)
    assert(S.State("compare") ~= "off", "one call only, the reader stays on")
end

function T.test_invalid_range_nil()
    local S = setup()
    assert(S.AtLeast(secret(0.4), 0.3, 1, 1) == nil)
end

function T.test_container_failure_turns_presence_off()
    local S = setup({ frameFail = true })
    assert(S.HasAura("party1", "x", { 1 }) == nil)
    assert(S.State("aura_presence") == "off")
end

function T.test_geometry_read_back_when_it_leaks()
    local S = setup({ geometryLeaks = true })
    local v = S.Number(secret(0.613), 0, 1, 0.01)
    near(v, 0.613, 1e-9, "direct read when the layout leaks")
    assert(fake.hits == 0, "no hit tests needed")
end

function T.test_errors_turn_reader_off_after_five()
    local S = setup()
    _G.GetCursorPosition = function() error("boom") end
    for _ = 1, 5 do assert(S.AtLeast(secret(0.4), 0.3, 0, 1) == nil) end
    assert(S.State("compare") == "off")
end

function T.test_dump_lines()
    local S = setup()
    S.Probe()
    local l = table.concat(S.DumpLines(), "\n")
    assert(l:find("compare: pass", 1, true) and l:find("Secret readers", 1, true), l)
end

return Mock.sandbox(T)
