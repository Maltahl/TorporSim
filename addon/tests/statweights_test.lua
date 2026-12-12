-- 4.20 F238 (naowh-stat-weights): honest upgrade %: power baseline from UnitStat, hit cap, bag partner for a two-hander, 0.5% floor,
-- "percent of the item replaced" option, last good power while stats are secret.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function link(id) return "|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h" end
local function setup(o)
    Mock.reset({ globals = o.globals })
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats = nil, nil, nil, nil
    local stats = o.stats or { 100, 0, 0, 0, 0 } -- str agi sta int spi (effective, gear included)
    _G.UnitStat = function(_, i) return stats[i], stats[i], 0, 0 end
    _G.GetHitModifier = function() return o.hit or 0 end
    _G.GetCombatRatingBonus = nil
    if o.class then _G.UnitClass = function() return o.class, o.class:upper() end end
    _G.UnitLevel = function() return o.level or 60 end
    _G.GetInventoryItemLink = function(_, slot) local id = (o.gear or {})[slot]; return id and link(id) end
    if o.bags then local l = {}; for i, id in ipairs(o.bags) do l[i] = link(id) end; Mock.with_bags(l) end
    _G.TorporSimDB = o.db or {}
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = o.data
    assert(loadfile(Mock.addon_dir .. "/Level.lua"))("TorporSim", ns)
    _G.TorporSim = ns
    return ns, ns.Level
end
local function near(a, b) assert(a and math.abs(a - b) < 1e-6, tostring(a) .. " ~= " .. tostring(b)) end

function T.test_power_includes_base_stats()
    -- melee weights (Enhancement by the mock's talents): str 2. Worn hands str 10 (worth 20), offered str 20 (worth 40): +20.
    local _, LV = setup({ gear = { [10] = 100 }, data = { "100;hands;10;leather;;str=10;Q", "101;hands;10;leather;;str=20;Q" } })
    near(LV.Power(), 200) -- 2 x 100 effective strength (the worn item's strength is in it); not the worn 20 alone
    local line, pct = LV.ValueLine(101)
    near(pct, 10) -- gear-only base would say +100%
    assert(line:find("+10.0%", 1, true), line)
end

function T.test_hit_past_cap_worth_zero()
    local _, LV = setup({ hit = 8, data = { "100;hands;10;leather;;agi=5,hit=1;Q" } })
    near((LV.GainOf({ id = 100, slot = "hands", score = 5 + 14, stats = { agi = 5, hit = 1 } })), 5)
    local _, LV2 = setup({ hit = 7.5, data = { "100;hands;10;leather;;agi=5,hit=1;Q" } })
    near((LV2.GainOf({ id = 100, slot = "hands", score = 5 + 14, stats = { agi = 5, hit = 1 } })), 5 + 7) -- half a percent under the cap
end

function T.test_dual_wield_cap_27()
    local data = { "200;oneHand;10;sword;;str=1;Q", "201;oneHand;10;sword;;str=1;Q", "100;hands;10;leather;;hit=1;Q" }
    local _, LV = setup({ class = "Warrior", hit = 8, gear = { [16] = 200, [17] = 201 }, data = data })
    near((LV.GainOf({ id = 100, slot = "hands", score = 14, stats = { hit = 1 } })), 14)
    local _, LV2 = setup({ class = "Warrior", hit = 8, gear = { [16] = 200 }, data = data })
    assert(not LV2.GainOf({ id = 100, slot = "hands", score = 14, stats = { hit = 1 } }) or LV2.GainOf({ id = 100, slot = "hands", score = 14, stats = { hit = 1 } }) <= 0)
end

local HANDS = { "300;twoHand;10;mace;;str=20;Q", "301;oneHand;10;mace;;str=15;Q", "302;offHand;10;shield;;str=8;Q",
    "303;offHand;10;shield;;str=2;Q", "304;oneHand;10;mace;;str=3;Q" }

function T.test_one_hander_pairs_with_bag_offhand()
    local ns, LV = setup({ gear = { [16] = 300 }, bags = { 302, 303 }, data = HANDS })
    local g, _, inv, partner = LV.GainOf({ id = 301, slot = "oneHand", score = 30, stats = { str = 15 } })
    near(g, 30 + 16 - 40); assert(inv == 16 and partner == 302, tostring(partner))
    local l1 = LV.TooltipLines(301)
    assert(l1 and l1:find("with", 1, true), tostring(l1))
    -- the other way: a shield offered while the two-hander is worn pairs with the best bag main hand
    local _, LV2 = setup({ gear = { [16] = 300 }, bags = { 301 }, data = HANDS })
    local g2, _, inv2, p2 = LV2.GainOf({ id = 302, slot = "offHand", score = 16, stats = { str = 8 } })
    near(g2, 16 + 30 - 40); assert(inv2 == 17 and p2 == 301)
    -- no partner in the bags: weighed alone against the two-hander (a loss, never a crash)
    local _, LV3 = setup({ gear = { [16] = 300 }, data = HANDS })
    local g3 = LV3.GainOf({ id = 301, slot = "oneHand", score = 30, stats = { str = 15 } })
    assert(g3 and g3 < 0, tostring(g3))
    assert(ns)
end

function T.test_partner_not_itself()
    local _, LV = setup({ class = "Warrior", gear = { [16] = 300 }, bags = { 301, 304 }, data = HANDS })
    local g, _, _, partner = LV.GainOf({ id = 301, slot = "oneHand", score = 30, stats = { str = 15 } })
    assert(partner == 304, tostring(partner)); near(g, 30 + 6 - 40)
end

function T.test_min_gain_half_percent()
    -- power 2 x 1000 = 2000: +8 is 0.4% (no line), +12 is 0.6% (a line)
    local data = { "100;hands;10;leather;;str=10;Q", "101;hands;10;leather;;str=14;Q", "102;hands;10;leather;;str=16;Q" }
    local _, LV = setup({ stats = { 1000, 0, 0, 0, 0 }, gear = { [10] = 100 }, data = data })
    assert(LV.TooltipLines(101) == nil and LV.UpgradeGain(101) == nil and LV.ValueLine(101) == nil)
    assert(LV.TooltipLines(102) and LV.UpgradeGain(102) and LV.ValueLine(102))
    local hands
    for _, r in ipairs(LV.Rows(60)) do if r.slot == 10 then hands = r end end
    assert(hands.best and hands.best.id == 102, tostring(hands.best and hands.best.id))
end

function T.test_replaced_pct_mode()
    local data = { "100;hands;10;leather;;str=10;Q", "101;hands;10;leather;;str=20;Q", "102;feet;10;leather;;str=20;Q" }
    local _, LV = setup({ gear = { [10] = 100 }, data = data, db = { settings = { replacedPct = true } } })
    local _, pct = LV.GainOf({ id = 101, slot = "hands", score = 40 })
    near(pct, 100) -- +20 over the worn 20
    local _, pct2 = LV.GainOf({ id = 102, slot = "feet", score = 40 })
    near(pct2, 20) -- nothing worn there: whole-character percent (40 / 200)
    local _, LV2 = setup({ gear = { [10] = 100 }, data = data })
    near(select(2, LV2.GainOf({ id = 101, slot = "hands", score = 40 })), 10)
end

function T.test_secret_stats_use_last_power()
    local secret = false
    local _, LV = setup({ gear = { [10] = 100 }, data = { "100;hands;10;leather;;str=10;Q", "101;hands;10;leather;;str=20;Q" },
        globals = { C_Secrets = { ShouldUnitStatsBeSecret = function() return secret end } } })
    near(LV.Power(), 200)
    secret = true
    _G.UnitStat = function() error("secret read") end
    near(LV.Power(), 200) -- last good value
    near(select(2, LV.ValueLine(101)), 10)
    LV.Invalidate() -- gear changed while secret: no stale number
    assert(LV.Power() == nil and LV.ValueLine(101) == nil)
end

return T
