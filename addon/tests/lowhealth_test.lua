-- ClassHelp.lua Low Health cue (F282, spec naowh-buff-reminders.md "Low Health" + s10 test names; plater-mob-health.md C2/C3).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

-- a secret number: any compare or arithmetic raises
local SECRET = setmetatable({}, {
    __lt = function() error("compared a secret") end, __le = function() error("compared a secret") end,
    __add = function() error("math on a secret") end, __sub = function() error("math on a secret") end,
    __div = function() error("math on a secret") end, __mul = function() error("math on a secret") end,
})

local st
local function obj()
    local f = { shown = false, scripts = {}, ev = {}, alphas = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetAlpha(a) self.alphas[#self.alphas + 1] = a; self.alpha = a end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:RegisterUnitEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:CreateTexture() return obj() end
    function f:CreateFontString() return obj() end
    function f:SetTexture(x) self.tex = x end
    function f:SetText(x) self.text = x end
    function f:EnableMouse(v) self.mouse = v end
    return f
end
local function setup(o)
    Mock.reset()
    st = { hp = 100, max = 100, dead = false, sounds = 0, items = { 5512 }, count = 3, curveAlpha = SECRET }
    for k, v in pairs(o or {}) do st[k] = v end
    _G.UnitHealth = function() return st.hp end
    _G.UnitHealthMax = function() return st.max end
    _G.UnitIsDeadOrGhost = function() return st.dead end
    _G.InCombatLockdown = function() return false end
    _G.issecretvalue = function(v) return v == SECRET end
    _G.PlaySound = function() st.sounds = st.sounds + 1 end
    _G.CreateColor = function(r, g, b, a) return { r, g, b, a } end
    _G.C_CurveUtil = { CreateColorCurve = function() return { SetType = function() end, AddPoint = function() end } end }
    _G.UnitHealthPercent = function(_, _, curve)
        st.curveUsed = curve
        return { GetRGBA = function() return 1, 1, 1, st.curveAlpha end }
    end
    _G.C_Item = { GetItemIconByID = function(id) return "icon" .. id end, GetItemCount = function() return st.count end }
    _G.CreateFrame = function() return obj() end
    _G.UIParent = obj()
    _G.TorporSimDB = st.fresh and {} or { hud = { low = { on = true } } } -- the cue is opt-in (spec hpCue.on=false); most tests turn it on
    _G.TorporSimCharDB = {}
    local ns = Mock.load("ClassHelp", "MobHealth", "Tools")
    ns.Macros = { Pick = function(kind) st.picked = kind; return st.items end }
    return ns.ClassHelp.Low, ns
end
local function health(L, hp) st.hp = hp; L.OnEvent("UNIT_HEALTH", "player") end

function T.test_low_health_curve_alpha()
    local L = setup()
    L.Apply()
    st.hp, st.max = SECRET, SECRET
    L.OnEvent("UNIT_HEALTH", "player") -- would raise on any compare
    local f = L.frame
    assert(st.curveUsed, "the alpha curve was not evaluated")
    assert(f.alpha == SECRET, "SetAlpha did not get the curve's alpha")
    assert(st.sounds == 0, "a sound played on a secret percent")
end

function T.test_low_health_plain_alpha_and_threshold()
    local L = setup()
    L.Apply()
    health(L, 60)
    assert(L.frame.alpha == 0, "shown above the threshold")
    health(L, 30)
    assert(L.frame.alpha == 1, "not shown at 30 %")
    L.Cfg().pct = 25
    health(L, 30)
    assert(L.frame.alpha == 0, "the threshold setting was ignored")
end

function T.test_low_health_sound_once_per_dip()
    local L = setup()
    L.Apply()
    for _, hp in ipairs({ 50, 30, 25, 40, 30 }) do health(L, hp) end
    assert(st.sounds == 2, "sounds: " .. st.sounds)
    L.Cfg().sound = false
    health(L, 80); health(L, 20)
    assert(st.sounds == 2, "sound played while off")
end

function T.test_low_health_offers_best_heal_item()
    local L = setup({ items = { 5512, 929 } })
    L.Apply()
    assert(st.picked == "heal", "not the TS Heal ladder")
    assert(L.frame.icon.tex == "icon5512" and L.frame.shown, "healthstone not offered first")
    assert(L.item == 5512)
end

function T.test_low_health_hidden_without_item_or_dead()
    local L = setup({ items = {} })
    L.Apply()
    assert(not L.frame or not L.frame.shown, "shown with nothing to use")
    st.items = { 929 }
    L.OnEvent("BAG_UPDATE_DELAYED")
    assert(L.frame.shown and L.item == 929, "a looted potion did not show")
    st.dead = true
    L.OnEvent("PLAYER_DEAD")
    assert(not L.frame.shown, "shown while dead")
end

function T.test_low_health_off_no_events()
    local L = setup()
    L.Cfg().on = false
    L.Apply()
    assert(not L.events, "events registered while off")
    L.Cfg().on = true
    L.Apply()
    assert(L.events.ev.UNIT_HEALTH and L.events.ev.BAG_UPDATE_DELAYED)
    L.Cfg().on = false
    L.Apply()
    assert(not L.events.ev.UNIT_HEALTH and not L.frame.shown, "turning off left it running")
end

function T.test_low_health_off_by_default()
    local L = setup({ fresh = true })
    L.Apply()
    assert(L.Cfg().on == false, "the cue (and its raid-warning sound) is on without the player asking")
    assert(not L.events, "events registered for an opt-in cue nobody turned on")
end

function T.test_low_health_frame_takes_no_clicks()
    local L = setup()
    L.Apply()
    assert(L.frame.mouse == false, "an alpha-0 frame would still catch clicks")
end

function T.test_low_health_john_tools()
    local L, ns = setup()
    L.RegisterTools()
    local TL = ns.Tools
    for _, n in ipairs({ "lowhealth.status", "lowhealth.toggle", "lowhealth.set_threshold" }) do assert(TL.reg[n], n .. " missing") end
    L.Apply(); health(L, 30)
    local r = TL.Call("lowhealth.status", {})
    assert(r.ok and r.r.on == true and r.r.pct == 35 and r.r.item == 5512 and r.r.low == true, "status")
    assert(not TL.Call("lowhealth.set_threshold", { pct = 95 }).ok, "threshold out of range accepted")
    assert(TL.Call("lowhealth.set_threshold", { pct = 20 }).ok and L.Cfg().pct == 20)
    local p = TL.reg["lowhealth.toggle"].run({})
    assert(p.label:find("Turn off")); p.click()
    assert(L.Cfg().on == false)
end

-- leave no fakes behind: later files (maptint) expect CreateFrame and these unset
local KEYS = { "CreateFrame", "UIParent", "UnitHealth", "UnitHealthMax", "UnitIsDeadOrGhost", "PlaySound", "CreateColor", "C_CurveUtil",
    "UnitHealthPercent", "C_Item", "InCombatLockdown" }
for k, f in pairs(T) do
    T[k] = function()
        local saved = {}
        for _, g in ipairs(KEYS) do saved[g] = _G[g] end
        local ok, err = pcall(f)
        for _, g in ipairs(KEYS) do _G[g] = saved[g] end
        assert(ok, err)
    end
end
return T
