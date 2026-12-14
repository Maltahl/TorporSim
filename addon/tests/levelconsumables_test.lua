-- LevelConsumables.lua (F421): the addon half of the Leveling Consumables planner. Same picks as the site's
-- site/guild/levelconsumables.js, same scanned table (TorporSim_Data/Consumables.lua <- site/data/level-consumables.json):
-- restore per copper, ties to Well Fed, then name, then id. A row exists only when the scan parsed a restore and a price.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(withData)
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Tools", "LevelConsumables")
    if withData ~= false then
        local d = Mock.data()
        assert(type(d.Consumables) == "table", "the generated Consumables table is there")
        rawset(ns, "Consumables", d.Consumables) -- the accessor does this in game; the test stands in for it
    end
    return ns, ns.LevelConsumables
end

function T.test_best_at_level_1_matches_the_site()
    local _, LC = setup()
    local b = LC.Best(1)
    eq(b.pending, false, "data is there")
    eq(b.food.name, "Brilliant Smallfish") -- 72 hp for 1c, well fed, reqLvl 0/1; the name tiebreak picks it over Cactus Apple Surprise
    eq(b.food.cost, 1)
    eq(b.food.wellFed, true)
    eq(b.topFood.name, "Roasted Quail") -- 2584 hp for 2g, reqLvl 1: the biggest meal at level 1
    eq(b.topFood.restore, 2584)
    eq(b.drink.name, "Crisp Spring Water") -- 191 mana for 1c
end

function T.test_best_at_level_5_and_25()
    local _, LC = setup()
    local c = LC.Best(5)
    eq(c.food.name, "Longjaw Mud Snapper") -- 664 hp for 1c, well fed
    eq(c.food.wellFed, true)
    eq(c.topFood.name, "Roasted Quail")
    eq(c.drink.name, "Crisp Spring Water")
    local d = LC.Best(25)
    eq(d.food.name, "Longjaw Mud Snapper")
    eq(d.topFood.name, "Roasted Quail")
end

function T.test_level_0_and_clamping()
    local _, LC = setup()
    local a = LC.Best(0)
    eq(a.food.name, "Cactus Apple Surprise") -- 72 hp for 1c, reqLvl 0
    eq(a.topFood.name, "Frog Leg Stew") -- 1054 hp for 62c, reqLvl 0
    eq(a.drink, nil, "no drink in the scan is usable at level 0")
    local lo = LC.Best(-3)
    eq(lo.level, 0, "a level below 0 clamps to 0")
    eq(lo.food.name, "Cactus Apple Surprise")
    eq(LC.Best(99).level, 60, "and above 60 to 60")
end

function T.test_without_the_data_it_says_pending_and_invents_nothing()
    local _, LC = setup(false)
    local b = LC.Best(5)
    eq(b.pending, true, "the item tables did not load")
    eq(b.food, nil)
    eq(b.drink, nil)
    eq(b.topFood, nil)
end

function T.test_the_level_is_remembered_on_this_character()
    local _, LC = setup()
    eq(LC.SetLevel(42), 42)
    eq(LC.Level(), 42)
    eq(_G.TorporSimCharDB.levelConsumables.level, 42, "it lives in TorporSimCharDB, like the other planners' state")
    LC.SetLevel("junk")
    eq(LC.Level(), 42, "junk does not move it")
    eq(LC.SetLevel(999), 60, "and it clamps")
end

function T.test_john_reads_the_same_picks()
    local ns, LC = setup()
    local tool = ns.Tools.reg["levelconsumables.best"]
    assert(tool, "levelconsumables.best registered")
    eq(tool.kind, "read")
    local out = tool.run({ level = 5 })
    eq(out.pending, false)
    eq(out.food.name, "Longjaw Mud Snapper")
    eq(out.topFood.name, "Roasted Quail")
    eq(out.drink.name, "Crisp Spring Water")
    local ns2 = setup(false)
    eq(ns2.Tools.reg["levelconsumables.best"].run({ level = 5 }).pending, true)
end

return T