-- MobHealth.lua (F370, spec plater-mob-health.md s8): fill, text ladder T1-T5, threshold C1-C4, learned max health.
-- Fake secrets carry their real value for the fake client; addon code that compares or does arithmetic on one errors.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local SEC = {}
local function boom() error("attempt to compare/arith a secret (mock)", 2) end
for _, k in ipairs({ "__lt", "__le", "__add", "__sub", "__mul", "__div", "__unm", "__concat", "__eq", "__len" }) do SEC[k] = boom end
local function secret(v) return setmetatable({ v = v }, SEC) end
local function real(v) if getmetatable(v) == SEC then return rawget(v, "v") end return v end
local fake, clock

local function newCurve(kind)
    local c = { pts = {}, typ = 0, kind = kind }
    function c:SetType(t) self.typ = t end
    function c:AddPoint(x, y) self.pts[#self.pts + 1] = { x = x, y = y }; table.sort(self.pts, function(a, b) return a.x < b.x end) end
    function c:Evaluate(x)
        local p = self.pts
        if x <= p[1].x then return p[1].y end
        for i = #p, 1, -1 do
            if x >= p[i].x then
                if self.typ == 1 or i == #p then return p[i].y end
                local a, b = p[i], p[i + 1]
                return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
            end
        end
    end
    return c
end
local function fontString()
    local fs = {}
    function fs:SetText(s) self.text = real(s); self.secretArg = getmetatable(s) == SEC end
    function fs:SetFormattedText(f, ...)
        self.secretArg = false
        local a = { ... }
        for i = 1, select("#", ...) do if getmetatable(a[i]) == SEC then self.secretArg = true end; a[i] = real(a[i]) end
        if fake.formatFails and self.secretArg then error("secret not allowed") end
        self.text = string.format(f, unpack(a, 1, select("#", ...)))
    end
    return fs
end
local function bar()
    local b = {}
    function b:SetMinMaxValues(lo, hi) self.lo, self.hi = real(lo), real(hi) end
    function b:SetValue(v) self.val = real(v); self.secretVal = getmetatable(v) == SEC end
    function b:SetAlpha(a) self.alpha = real(a); self.secretAlpha = getmetatable(a) == SEC end
    return b
end

local function setup()
    Mock.reset()
    clock = 0
    fake = { units = {}, combat = false, reads = 0 }
    local function U(u) return fake.units[u] or {} end
    local function wrap(u, v) if U(u).secret then return secret(v) end return v end
    _G.GetTime = function() return clock end
    _G.InCombatLockdown = function() return fake.combat end
    _G.issecretvalue = function(v) return getmetatable(v) == SEC end
    _G.UnitHealth = function(u) return wrap(u, U(u).hp) end
    _G.UnitHealthMax = function(u) if U(u).maxSecret or U(u).secret then return secret(U(u).max) end return U(u).max end
    _G.UnitHealthMissing = function(u) return wrap(u, U(u).max - U(u).hp) end
    _G.UnitHealthPercent = function(u, _, curve)
        local x = U(u).hp / U(u).max
        local y = curve and curve:Evaluate(x) or x
        if type(y) == "table" and y.GetRGBA then
            if U(u).secret then local r, g, b, a = y:GetRGBA(); return { GetRGBA = function() return secret(r), secret(g), secret(b), secret(a) end } end
            return y
        end
        return wrap(u, y)
    end
    _G.UnitIsDead = function(u) return U(u).dead or false end
    _G.UnitGUID = function(u) if U(u).guidSecret then return secret(U(u).guid) end return U(u).guid end
    _G.UnitLevel = function(u) return U(u).level or 60 end
    _G.UnitIsPlayer = function(u) return U(u).player or false end
    _G.UnitPlayerControlled = function(u) return U(u).player or U(u).pet or false end
    _G.AbbreviateNumbers = function(n)
        if getmetatable(n) == SEC and fake.abbrevFails then error("secret not allowed") end
        local v = real(n)
        local s = v >= 1e6 and string.format("%.1fM", v / 1e6) or v >= 1e3 and string.format("%.1fK", v / 1e3) or tostring(v)
        if getmetatable(n) == SEC then return secret(s) end
        return s
    end
    _G.CreateColor = function(r, g, b, a) return { GetRGBA = function() return r, g, b, a end } end
    _G.C_CurveUtil = { CreateCurve = function() return newCurve("n") end, CreateColorCurve = function() return newCurve("c") end }
    _G.CreateUnitHealPredictionCalculator = nil
    _G.UnitGetDetailedHealPrediction = nil
    _G.GetBuildInfo = function() return fake.version or "1.60.1", "71139", "x", 16001 end
    local ns = Mock.load("Tools", "MobHealth")
    -- the F295 readers: plain answers from the real value behind the secret, counted
    ns.Secrets = {
        Number = function(v, lo, hi, prec) fake.reads = fake.reads + 1; if fake.noReaders then return nil end; local x = real(v); return math.floor(x / prec + 0.5) * prec end,
        Large = function(v) fake.reads = fake.reads + 1; if fake.noReaders then return nil end; return real(v) end,
        AtLeast = function(v, t) fake.reads = fake.reads + 1; if fake.noReaders then return nil end; return real(v) >= t end,
        IsOn = function() return not fake.readersOff end,
    }
    return ns.MobHealth, ns
end
local function mob(u, t) t.guid = t.guid or "Creature-0-1-2-3-" .. (t.npc or 448) .. "-0000AB"; fake.units[u] = t; return t end

function T.test_plain_formats_in_lua()
    local MH = setup()
    mob("target", { hp = 12345, max = 20000 })
    local fs = fontString()
    assert(MH.Text(fs, "target", "current") == "T1" and fs.text == "12.3k", fs.text)
    MH.Text(fs, "target", "percent"); assert(fs.text == "62%", fs.text)
    MH.Text(fs, "target", "both"); assert(fs.text == "12.3k - 62%", fs.text)
    MH.Text(fs, "target", "missing"); assert(fs.text == "7.7k", fs.text)
    MH.Text(fs, "target", "curmax"); assert(fs.text == "12.3k / 20.0k", fs.text)
    assert(not fs.secretArg)
end

function T.test_secret_goes_to_sinks()
    local MH = setup()
    mob("target", { hp = 12345, max = 20000, secret = true })
    local b, fs = bar(), fontString()
    MH.Fill(b, "target")
    assert(b.val == 12345 and b.hi == 20000 and b.secretVal, "fill via sinks")
    assert(MH.Text(fs, "target", "current") == "T2", "sink text")
    assert(fs.secretArg and fs.text == "12.3K", fs.text)
    assert(fake.reads == 0, "no reader when the sink works")
end

function T.test_fill_uses_calculator_when_present()
    local MH = setup()
    mob("target", { hp = 300, max = 1000, secret = true })
    local made, filled = 0, 0
    _G.CreateUnitHealPredictionCalculator = function()
        made = made + 1
        local c = {}
        function c:SetMaximumHealthMode(m) self.mode = m end
        function c:SetDamageAbsorbClampMode(m) self.clamp = m end
        function c:GetCurrentHealth() return secret(self.hp) end
        function c:GetMaximumHealth() return secret(self.max) end
        function c:GetTotalDamageAbsorbs() return secret(50) end
        return c
    end
    _G.UnitGetDetailedHealPrediction = function(u, _, c) filled = filled + 1; c.hp, c.max = fake.units[u].hp, fake.units[u].max end
    local b, ab = bar(), bar()
    MH.Fill(b, "target", ab); MH.Fill(b, "target", ab)
    assert(made == 1 and filled == 2, "one calculator per bar")
    assert(b.val == 300 and b.hi == 1000 and ab.val == 50, "calculator values to the sinks")
end

function T.test_percent_curve_sink()
    local MH = setup()
    mob("target", { hp = 400, max = 1000, secret = true })
    local fs = fontString()
    assert(MH.Text(fs, "target", "percent") == "T2")
    assert(fs.secretArg and fs.text == "40%", fs.text)
end

function T.test_reader_used_when_sinks_fail()
    local MH = setup()
    fake.abbrevFails, fake.formatFails = true, true
    mob("target", { hp = 6130, max = 10000, secret = true })
    local fs = fontString()
    assert(MH.Text(fs, "target", "percent") == "T3", "falls to the reader")
    assert(fs.text == "61%", fs.text)
    assert(MH.Probe().t2 == "error", "probe remembers the refusal")
end

function T.test_estimate_prefix()
    local MH = setup()
    fake.abbrevFails, fake.formatFails = true, true
    local m = mob("target", { hp = 5000, max = 5000, npc = 448, level = 12 })
    MH.Learn("target")
    m.hp, m.secret = 2000, true
    _G.TorporSim.Secrets.Large = function() return nil end -- the current number cannot be read, the percent can
    local fs = fontString()
    assert(MH.Text(fs, "target", "current") == "T4")
    assert(fs.text == "~2.0k", fs.text)
end

function T.test_unknown_hides_text()
    local MH = setup()
    fake.abbrevFails, fake.formatFails, fake.readersOff = true, true, true
    mob("target", { hp = 50, max = 100, secret = true })
    local b, fs = bar(), fontString()
    MH.Fill(b, "target")
    assert(MH.Text(fs, "target", "percent") == "T5" and fs.text == "", "hidden")
    assert(b.val == 50, "the bar still has its value")
    MH.Text(fs, "target", "percent", { hideUnknown = false }); assert(fs.text == "?")
end

function T.test_dead_and_critter()
    local MH = setup()
    mob("target", { hp = 0, max = 100, dead = true, secret = true })
    local fs = fontString()
    MH.Text(fs, "target", "percent"); assert(fs.text == "Dead")
    mob("target", { hp = 1, max = 1 })
    MH.Text(fs, "target", "percent"); assert(fs.text == "")
end

function T.test_ghost()
    local MH = setup()
    mob("target", { hp = 1, max = 100, player = true })
    _G.UnitIsGhost = function(u) return u == "target" end
    local fs = fontString()
    local rung = MH.Text(fs, "target", "percent")
    assert(rung == "ghost" and fs.text == "Ghost", "a ghost is not at 1%: " .. tostring(rung) .. " " .. tostring(fs.text))
    _G.UnitIsGhost = nil
end

function T.test_threshold_colour_curve()
    local MH = setup()
    local m = mob("target", { hp = 150, max = 1000, secret = true })
    local overlay = bar()
    assert(MH.Indicator({ overlay }, "target", 20, 0.8) == "C2")
    assert(overlay.secretAlpha and math.abs(overlay.alpha - 0.8) < 1e-9, "below: shown " .. tostring(overlay.alpha))
    m.hp = 250
    MH.Indicator({ overlay }, "target", 20, 0.8)
    assert(overlay.alpha == 0, "above: hidden")
    m.secret = false; m.hp = 100
    assert(MH.Indicator({ overlay }, "target", 20, 0.8) == "C1" and overlay.alpha == 0.8)
end

function T.test_threshold_reader_bool()
    local MH = setup()
    local m = mob("target", { hp = 150, max = 1000, secret = true })
    assert(MH.Below("target", 20) == true)
    m.hp = 250
    assert(MH.Below("target", 20) == false)
    fake.noReaders = true
    assert(MH.Below("target", 20) == nil, "C4: unknown")
end

function T.test_learn_only_plain_out_of_combat()
    local MH = setup()
    mob("target", { hp = 900, max = 900, maxSecret = true, npc = 100 })
    MH.Learn("target"); assert(MH.Learned(100, 60) == nil, "secret max not recorded")
    mob("target", { hp = 900, max = 900, npc = 100 })
    fake.combat = true
    MH.Learn("target"); assert(MH.Learned(100, 60) == nil, "in combat not recorded")
    fake.combat = false
    MH.Learn("target"); assert(MH.Learned(100, 60) == 900)
    mob("target", { hp = 800, max = 800, npc = 100 }); MH.Learn("target"); assert(MH.Learned(100, 60) == 900, "highest kept")
    mob("target", { hp = 9, max = 9, npc = 101, player = true }); MH.Learn("target"); assert(MH.Learned(101, 60) == nil, "players skipped")
    mob("target", { hp = 9, max = 9, npc = 102, level = -1 }); MH.Learn("target"); assert(MH.Learned(102, -1) == 9, "?? boss key -1")
end

function T.test_learn_cap_and_build_reset()
    local MH = setup()
    MH.CAP = 10
    for i = 1, 11 do mob("target", { hp = 100, max = 100, npc = 1000 + i }); MH.Learn("target") end
    assert(MH.Count() <= 5, "halved, got " .. MH.Count())
    assert(MH.Learned(1011, 60) == 100 and MH.Learned(1001, 60) == nil, "least recent dropped")
    fake.version = "1.61.0"
    assert(MH.Learned(1011, 60) == nil and MH.Count() == 0, "new build clears")
end

function T.test_guid_change_drops_read()
    local MH = setup()
    fake.abbrevFails, fake.formatFails = true, true
    local m = mob("target", { hp = 600, max = 1000, secret = true })
    local n = _G.TorporSim.Secrets.Number
    _G.TorporSim.Secrets.Number = function(...) m.guid = "Creature-0-1-2-3-999-0000CD"; return n(...) end
    local fs = fontString()
    assert(MH.Text(fs, "target", "percent") == "T5", "read dropped")
end

function T.test_budget_per_unit()
    local MH = setup()
    fake.abbrevFails, fake.formatFails = true, true
    local m = mob("target", { hp = 600, max = 1000, secret = true })
    local fs = fontString()
    MH.Text(fs, "target", "percent")
    local r = fake.reads
    m.hp = 300; clock = 0.1
    MH.Text(fs, "target", "percent")
    assert(fake.reads == r and fs.text == "60%", "cached within 0.25 s")
    clock = 0.3
    MH.Text(fs, "target", "percent"); assert(fs.text == "30%")
end

function T.test_missing_unit_keeps_t2()
    local MH = setup()
    local fs = fontString()
    MH.Text(fs, "focus", "percent") -- no focus: health is nil, not secret
    assert(fs.text == "", "no unit, no text")
    assert(MH.Probe().t2 ~= "error", "a missing unit must not turn T2 off for the session")
    mob("target", { hp = 12345, max = 20000, secret = true })
    assert(MH.Text(fs, "target", "current") == "T2")
end

function T.test_secret_guid_reader_no_compare()
    local MH = setup()
    fake.abbrevFails, fake.formatFails = true, true
    local m = mob("target", { hp = 600, max = 1000, secret = true, guidSecret = true })
    local fs = fontString()
    MH.Text(fs, "target", "percent"); assert(fs.text == "60%", fs.text)
    local r = fake.reads
    m.hp = 300; clock = 0.1
    MH.Text(fs, "target", "percent") -- second read in the budget window: must not compare the secret GUIDs
    assert(fake.reads == r and fs.text == "60%", "cached within 0.25 s")
end

function T.test_john_tools()
    local MH, ns = setup()
    mob("target", { hp = 500, max = 1000, npc = 7 })
    MH.Learn("target")
    local r = ns.Tools.Call("health.current", {})
    assert(r.ok and r.r.pct == 50 and r.r.max == 1000 and r.r.npc == 7, "target read")
    assert(ns.Tools.Call("health.learned", { npc = 7, level = 60 }).r.max == 1000)
    assert(ns.Tools.Call("health.set_learning", { on = false }).ok and not MH.LearnOn())
    assert(ns.Tools.Call("health.forget", {}).ok and MH.Count() == 0)
    for _, t in ipairs(ns.Tools.List()) do if t.name:find("^health%.") then assert(t.kind ~= "prepare") end end
end

return T
