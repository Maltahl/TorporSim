-- TooltipSkin.lua (F327): GameTooltip styled in place through TooltipDataProcessor post-calls: border by item quality, class-coloured
-- unit names, guild + target lines, a health bar fed by the sink readers only. Secrets (Mock.SECRET) raise on compare/arith.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local posts, made
-- the globals a test overrides are put back after each test, so later files see the client they expect
local KEYS = { "InCombatLockdown", "Enum", "TooltipDataProcessor", "GameTooltip", "RAID_CLASS_COLORS", "GetItemInfo", "CreateFrame", "UnitExists",
    "UnitIsPlayer", "UnitClass", "UnitName", "GetGuildInfo", "UnitHealth", "UnitHealthMax", "TorporSimDB", "TorporSimCharDB", "TorporSim" }
local saved = {}
for _, k in ipairs(KEYS) do saved[k] = _G[k] end
local function newTip()
    local t = { lines = {}, border = nil, unit = "target", shown = true }
    function t:AddLine(s) self.lines[#self.lines + 1] = s end
    function t:SetBackdropBorderColor(r, g, b) self.border = { r, g, b } end
    function t:GetUnit() return "Ignored", self.unit end
    function t:IsShown() return true end
    function t:GetWidth() return 150 end
    return t
end
local function bar()
    local b = { min = nil, val = nil, color = nil }
    function b:SetMinMaxValues(lo, hi) self.min, self.max = lo, hi end
    function b:SetValue(v) self.val = v end
    function b:SetStatusBarColor(r, g, bb) self.color = { r, g, bb } end
    function b:SetPoint() end
    function b:SetHeight() end
    function b:SetStatusBarTexture() end
    function b:Show() self.shown = true end
    function b:Hide() self.shown = false end
    return b
end
local function setup()
    for _, k in ipairs(KEYS) do _G[k] = saved[k] end
    Mock.reset()
    posts, made = {}, 0
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return Mock.combat end
    _G.Enum = { TooltipDataType = { Item = 0, Unit = 2 } }
    _G.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) posts[kind] = fn end }
    _G.GameTooltip = newTip()
    _G.RAID_CLASS_COLORS = { MAGE = { r = 0.25, g = 0.78, b = 0.92 } }
    _G.GetItemInfo = function(id) if id == 7717 then return "Ravager", nil, 4 end end
    _G.UnitExists = function() return true end
    _G.UnitIsPlayer = function() return true end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.UnitName = function(u) if u == "targettarget" then return "Brannoc" end return "Ilvara" end
    _G.GetGuildInfo = function() return "Torpor" end
    _G.UnitHealth = function() if Mock.combat then return Mock.SECRET end return 300 end
    _G.UnitHealthMax = function() if Mock.combat then return Mock.SECRET end return 500 end
    local ns = Mock.load("Diagnostics", "Json", "Settings", "Tools", "MobHealth", "TooltipSkin")
    _G.CreateFrame = function() made = made + 1; return bar() end -- after load: the bar is the only frame the skin may make
    return ns
end

function T.test_hooks_item_and_unit_post_calls_only()
    local ns = setup()
    assert(posts[0] and posts[2], "item and unit post-calls registered")
    eq(ns.TooltipSkin.On(), true, "default on")
end

function T.test_stale_bar_and_border_are_reset()
    local ns = setup()
    local tip = _G.GameTooltip
    posts[2](tip, {})
    assert(ns.TooltipSkin.bar.shown, "bar shown for a unit")
    posts[0](tip, { id = 7717 })
    eq(ns.TooltipSkin.bar.shown, false, "an item tooltip after a unit one carries no stale bar")
    posts[2](tip, {})
    _G.UnitIsPlayer = function() return false end
    posts[2](tip, {})
    eq(tip.border[1], 1, "a mob after a player: border back to default")
    posts[2](tip, {})
    ns.TooltipSkin.SetOn(false)
    posts[0](tip, { id = 7717 })
    eq(ns.TooltipSkin.bar.shown, false, "skin off hides a leftover bar")
end

function T.test_item_border_by_quality()
    setup()
    posts[0](_G.GameTooltip, { id = 7717 })
    local b = _G.GameTooltip.border
    assert(b and b[1] == 0.64 and b[3] == 0.93, "epic purple border")
end

function T.test_item_secret_id_is_ignored()
    setup()
    posts[0](_G.GameTooltip, { id = Mock.SECRET })
    local b = _G.GameTooltip.border
    assert(b == nil or (b[1] == 1 and b[2] == 1 and b[3] == 1), "a secret id never colours the border (default only)")
end

function T.test_unit_name_class_colour_guild_and_target_line()
    setup()
    local tip = _G.GameTooltip
    tip.lines = {}
    posts[2](tip, {})
    eq(tip.border[1], 0.25, "border takes the class colour")
    local joined = table.concat(tip.lines, "|")
    assert(joined:find("Torpor", 1, true), "guild line: " .. joined)
    assert(joined:find("Brannoc", 1, true), "target line: " .. joined)
end

function T.test_health_bar_is_a_sink_and_survives_secrets()
    local ns = setup()
    local tip = _G.GameTooltip
    posts[2](tip, {})
    assert(ns.TooltipSkin.bar, "bar built out of combat")
    eq(ns.TooltipSkin.bar.val, 300)
    Mock.combat = true
    posts[2](tip, {}) -- secret health: no compare, no arithmetic, no error
    Mock.combat = false
end

function T.test_no_frame_created_in_combat()
    local ns = setup()
    Mock.combat = true
    posts[2](_G.GameTooltip, {})
    eq(made, 0, "no CreateFrame in combat")
    eq(ns.TooltipSkin.bar, nil)
    Mock.combat = false
end

function T.test_off_skips_everything()
    local ns = setup()
    ns.TooltipSkin.SetOn(false)
    posts[0](_G.GameTooltip, { id = 7717 })
    eq(_G.GameTooltip.border, nil)
    eq(#_G.GameTooltip.lines, 0)
end

function T.test_non_player_unit_gets_no_guild_line()
    setup()
    _G.UnitIsPlayer = function() return false end
    _G.UnitClass = function() return "Warrior", "WARRIOR" end
    posts[2](_G.GameTooltip, {})
    assert(not table.concat(_G.GameTooltip.lines, "|"):find("Torpor", 1, true))
end

function T.test_john_tools_booleans_and_counts_only()
    local ns = setup()
    local TL = ns.Tools
    local r = TL.Call("tooltipskin.status", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.on, true); eq(type(r.r.hooks), "number")
    for _, v in pairs(r.r) do assert(type(v) == "boolean" or type(v) == "number", "booleans/counts only") end
    local p = TL.Call("tooltipskin.set_on", { on = false })
    assert(p.ok, tostring(p.err))
    eq(ns.TooltipSkin.On(), true, "toggle waits for the confirm click")
    TL.Click(1)
    eq(ns.TooltipSkin.On(), false)
    assert(not TL.ProtectedName("tooltipskin.set_on"))
end

for name, fn in pairs(T) do
    T[name] = function() local ok, e = pcall(fn); Mock.combat = false; for _, k in ipairs(KEYS) do _G[k] = saved[k] end; if not ok then error(e, 0) end end
end
return T
