-- SleepingBags.lua (4.21 P5): the Sleeping Bag Tracker. Which bags you own and where each one is parked, so the camp planner can
-- tell you which camps are covered. The bag list is PENDING until parsed in game; the tracker works off what you tell it.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Tools", "SleepingBags")
    return ns, ns.SleepingBags
end

function T.test_data_is_marked_pending()
    local _, SB = load()
    eq(SB.PENDING, true, "unverified data flag")
    eq(#SB.BAGS, 0, "no bag rows invented")
end

function T.test_summary_counts_bags_per_camp()
    local _, SB = load()
    local s = SB.Summary({ A = "Thelsmar", B = "Thelsmar", C = "Hyjal" })
    eq(s.count, 3, "count")
    eq(s.byCamp.Thelsmar, 2, "two at Thelsmar")
    eq(s.byCamp.Hyjal, 1, "one at Hyjal")
    eq(s.byCamp.Orgrimmar, nil, "no phantom camps")
    eq(SB.Summary(nil).count, 0, "nil is empty")
    eq(SB.Summary("x").count, 0, "junk is empty")
end

function T.test_set_and_clear_remember_your_bags()
    local _, SB = load()
    SB.SetBag("Wooly Nightcrawler Harness", "Thelsmar")
    eq(SB.MyState()["Wooly Nightcrawler Harness"], "Thelsmar", "stored")
    SB.SetBag("  ", "Thelsmar")
    eq(SB.MyState()["Wooly Nightcrawler Harness"], "Thelsmar", "junk name leaves it")
    SB.SetBag("Wooly Nightcrawler Harness", nil)
    eq(SB.MyState()["Wooly Nightcrawler Harness"], nil, "nil camp removes the bag")
    SB.SetBag("Second Bag", "Hyjal")
    SB.ClearBag("Second Bag")
    eq(SB.MyState()["Second Bag"], nil, "clear removes it")
    SB.SetBag("Bad", 42)
    eq(SB.MyState()["Bad"], nil, "junk camp leaves nothing")
end

function T.test_rows_say_pending_and_list_placed_bags()
    local _, SB = load()
    SB.SetBag("Wooly Nightcrawler Harness", "Thelsmar")
    local rows = SB.Rows()
    eq(rows[1].k, "sec", "section first")
    local pending, placed = false, false
    for _, r in ipairs(rows) do
        if r.name:find("pending: data not parsed yet") then pending = true end
        if r.name:find("Wooly Nightcrawler Harness") and tostring(r.sub):find("Thelsmar") then placed = true end
    end
    assert(pending, "the bag list says pending while the table is empty")
    assert(placed, "placed bags show where they are parked")
end

return T