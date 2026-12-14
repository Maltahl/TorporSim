-- 4.21 P4.3: the right column of the two-pane finder (master prompt PHASE 4.3): five tabs (+ Create, Your Group,
-- Filters, Whispers, Allies & Raid Manager) as plain data, and PlayerMarks upgraded to auto-track "grouped together"
-- and "whispered" history plus 0-3 stars next to like/avoid and the note.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.time = function() return 5000 end
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "LFGCards", "LFGWindow", "PlayerMarks")
    return ns, ns.LFGWindow, ns.PlayerMarks
end

function T.test_right_column_has_five_tabs_in_order()
    local _, W = setup()
    eq(#W.TABS, 5)
    eq(W.TABS[1], "+ Create"); eq(W.TABS[2], "Your Group"); eq(W.TABS[3], "Filters")
    eq(W.TABS[4], "Whispers"); eq(W.TABS[5], "Allies & Raid Manager")
    eq(W.TAB_CONTENT.create, "LFGPost"); eq(W.TAB_CONTENT.group, "LFGLeader")
    eq(W.TAB_CONTENT.filters, "LFGFilter"); eq(W.TAB_CONTENT.whispers, "LFGChat")
    eq(W.TAB_CONTENT.allies, "Allies")
    eq(W.Select("Filters"), "filters"); eq(W.Select("nope"), nil)
end

function T.test_grouped_together_and_whispered_are_auto_tracked()
    local _, _, PM = setup()
    assert(PM.Grouped("Bo Smith"))
    local m = PM.Get("Bo Smith")
    eq(m.g, 5000); eq(m.gn, 1)
    _G.time = function() return 9000 end
    assert(PM.Grouped("Bo Smith"))
    eq(PM.Get("Bo Smith").gn, 2, "grouped twice")
    assert(PM.Whispered("Bo Smith"))
    eq(PM.Get("Bo Smith").w, 9000); eq(PM.Get("Bo Smith").wn, 1)
    eq(PM.Grouped(nil), nil, "a secret name is never tracked")
end

function T.test_stars_clamp_to_three_and_zero_clears()
    local _, _, PM = setup()
    assert(PM.Star("Ann Stone", 2))
    eq(PM.Get("Ann Stone").s, 2)
    assert(PM.Star("Ann Stone", 9))
    eq(PM.Get("Ann Stone").s, 3, "clamped to three stars")
    assert(PM.Star("Ann Stone", 0))
    eq(PM.Get("Ann Stone").s, nil, "zero clears the stars")
    eq(PM.Star("Ann", 2), nil, "a first name alone is not a key")
end

function T.test_rows_carry_history_and_stars_for_the_players_page()
    local _, _, PM = setup()
    PM.Grouped("Bo Smith"); PM.Whispered("Bo Smith"); PM.Star("Bo Smith", 3); PM.Set("Bo Smith", "avoid", "pulls")
    local m = PM.Get("Bo Smith")
    eq(m.k, "avoid"); eq(m.s, 3); eq(m.gn, 1); eq(m.wn, 1)
    PM.Set("Al Wolf", "like", nil, "WARRIOR")
    local found
    for _, r in ipairs(PM.Rows()) do if r.n == "Bo Smith" then found = r end end
    assert(found and found.m and found.m.gn == 1 and found.m.s == 3)
end

return T