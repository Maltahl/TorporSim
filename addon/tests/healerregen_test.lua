-- 4.20 F240 (naowh-stat-weights, healer mana option): Spirit and Intellect priced in mp5 from the player's own mana regen.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(o)
    Mock.reset({ globals = o.globals })
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats = nil, nil, nil, nil
    _G.UnitClass = function() return "Priest", "PRIEST" end
    _G.UnitLevel = function() return 60 end
    _G.UnitStat = function(_, i) local v = ({ 20, 20, 40, 100, o.spirit or 80 })[i]; return v, v, 0, 0 end
    _G.InCombatLockdown = function() return o.combat == true end
    _G.GetManaRegen = o.regen or function() return 10, 4 end -- idle, casting per second
    _G.TorporSimDB, _G.TorporSimCharDB = o.db or {}, nil
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = {}
    assert(loadfile(Mock.addon_dir .. "/Level.lua"))("TorporSim", ns)
    _G.TorporSim = ns
    return ns, ns.Level
end
local function near(a, b) assert(a and math.abs(a - b) < 1e-6, tostring(a) .. " ~= " .. tostring(b)) end
local ON = { settings = { healerRegen = true } }

function T.test_spirit_priced_from_casting_share()
    -- at 80 Spirit: 0.125 mana/s per point x 5 = 0.625 mp5, kept 4/10 while casting = 0.25
    local _, LV = setup({ db = ON })
    local m = LV.ManaPrice()
    near(m.spi, 0.25)
end

function T.test_spirit_below_50_regens_double()
    local _, LV = setup({ db = ON, spirit = 40 })
    near(LV.ManaPrice().spi, 0.5) -- 0.25 x 5 x 0.4
end

function T.test_intellect_priced_over_fight()
    -- 15 mana per point over 180 s = 1/12 mana/s = 0.41666 mp5
    local _, LV = setup({ db = ON })
    near(LV.ManaPrice().int, 15 / 180 * 5)
end

function T.test_off_by_default_and_healers_only()
    local _, LV = setup({})
    local w0 = LV.Weights()
    near(w0.spi, 0.2) -- untouched default healer weights
    local _, LV2 = setup({ db = ON })
    local w = LV2.Weights()
    near(w.spi, 0.25); near(w.int, 15 / 180 * 5)
    -- a caster tree never gets mana pricing
    local _, LV3 = setup({ db = ON })
    _G.TorporSimCharDB = { lvSpec = 3 } -- priest Shadow = caster role
    LV3.Invalidate()
    near(LV3.Weights().spi, 0.1)
end

function T.test_plan_weights_never_overwritten()
    local _, LV = setup({ db = { settings = { healerRegen = true },
        plan = { pawn = '( Pawn: v1: "x": Class=Priest, Healing=1, Spirit=0.9, Intellect=0.8 )' } } })
    local w, label = LV.Weights()
    near(w.spi, 0.9); near(w.int, 0.8)
    assert(label == "plan weights", tostring(label))
end

function T.test_secret_or_combat_uses_last_good_regen()
    local secret = false
    local _, LV = setup({ db = ON, globals = { C_Secrets = { ShouldUnitStatsBeSecret = function() return secret end } } })
    near(LV.ManaPrice().spi, 0.25)
    secret = true
    _G.GetManaRegen = function() error("secret read") end
    near(LV.ManaPrice().spi, 0.25) -- last good value
    local _, LV2 = setup({ db = ON, combat = true, regen = function() error("no read in combat") end })
    assert(LV2.ManaPrice() == nil) -- never read, never invented
end

function T.test_mana_line_percent()
    -- +10 Spirit at 0.25 mp5 = 2.5 mp5 on a 100 mp5 casting pool: "+2.5% mana"
    local _, LV = setup({ db = ON, regen = function() return 50, 20 end }) -- casting pool 20 x 5 = 100 mp5, share 0.4
    near(LV.ManaGainPct({ spi = 10 }), 2.5)
    near(LV.ManaGainPct({ int = 12 }), 12 * (15 / 180 * 5)) -- 5%
    assert(LV.ManaGainPct({ str = 5 }) == nil)
end

function T.test_tool_mana_weights()
    local ns = Mock.load("Json", "Settings", "Tools")
    local TL = ns.Tools
    local r = TL.reg["gear.mana_weights"]
    assert(r and r.kind == "read", "tool registered as a read")
end

return T
