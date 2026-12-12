-- 4.20.1 Market item detail (in game 2026-12-12): x dates that ran together, the Blackwater title that wrapped onto the grid,
-- cut grid values ("3348 in 1...", "needs 2 s..."). The drawn pane is checked by tools/ui-harness/review_market_polish.lua.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.TorporSimDB = {}
    return Mock.load("Json", "AH", "Market").Market
end

function T.test_tick_labels_that_collide_are_dropped()
    local M = setup()
    -- the owner's left chart: "29 Nov" ends at 30, "12 Dec 05:51" starts at 103, a 36 px tick at 82 touches it: dropped
    assert(#M.FitTicks({ { 82, 36 } }, 30, 103, 10) == 0)
    -- room for it: kept
    local k = M.FitTicks({ { 70, 36 } }, 30, 140, 10)
    assert(#k == 1 and k[1] == 1)
    -- two ticks that touch each other: the first stays, the second goes; the third clears both
    k = M.FitTicks({ { 80, 40 }, { 110, 40 }, { 170, 40 } }, 30, 260, 10)
    assert(#k == 2 and k[1] == 1 and k[2] == 3, #k)
    assert(#M.FitTicks(nil, 0, 100, 10) == 0)
end

function T.test_narrow_grid_values_are_short()
    local M = setup()
    local m = { qty = 3348, n = 1448, at = 0, mv = 5800, min = 5700 }
    local c = M.Grid(m, true, 60)
    assert(c[1][2] == "3,348", c[1][2])
    assert(c[3][4] == "-", "no trend yet: a dash in a narrow cell")
    local f = M.Grid(m, false, 60)
    assert(f[1][2] == "3348 in 1448 auctions" and f[3][4] == "needs 2 scans", "the long form (the cell's tooltip)")
end

function T.test_short_titles()
    local M = setup()
    assert(M.AHTitle("Neutral") == "Blackwater auction house (neutral)" and M.AHTitle("Neutral", true) == "Blackwater (neutral)")
    assert(M.AHTitle("Alliance") == "Alliance auction house" and M.AHTitle("Alliance", true) == "Alliance AH")
end

return T
