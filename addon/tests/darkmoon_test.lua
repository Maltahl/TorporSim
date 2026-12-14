-- Darkmoon.lua (4.21 P5): the Faire ticket calculator. The prize and turn-in tables are PENDING, so tests pin the maths and the
-- pending wording, never real token costs.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "Darkmoon")
    return ns, ns.Darkmoon
end

function T.test_data_is_marked_pending()
    local _, DM = load()
    eq(DM.PENDING, true, "unverified data flag")
    eq(#DM.PRIZES, 0, "prizes pending")
    eq(#DM.TURNS, 0, "turn-ins pending")
end

function T.test_weeks_rounds_up_and_junk_leaves_nil()
    local _, DM = load()
    eq(DM.Weeks(10, 25), 3, "2.5 weeks rounds up")
    eq(DM.Weeks(10, 30), 3, "exact weeks stay exact")
    eq(DM.Weeks(0, 25), nil, "no tickets: no answer")
    eq(DM.Weeks(10, 0), nil, "nothing to buy")
    eq(DM.Weeks(nil, 25), nil, "no rate")
    eq(DM.Weeks("x", 25), nil, "junk rate")
end

function T.test_left_is_the_gap_and_never_negative()
    local _, DM = load()
    eq(DM.Left(25, 10), 15, "gap")
    eq(DM.Left(10, 25), 0, "afforded")
    eq(DM.Left(nil, 25), nil, "no cost")
    eq(DM.Left(25, nil), nil, "no tickets")
end

function T.test_affordable_lists_what_the_tickets_cover()
    local _, DM = load()
    local r = DM.Affordable({ { id = 1, name = "A", tickets = 10 }, { id = 2, name = "B", tickets = 25 }, { id = 3, name = "C", tickets = 5 } }, 20)
    local ids = {}
    for _, x in ipairs(r.ids) do ids[#ids + 1] = x end
    eq(ids[1], 1); eq(ids[2], 3); eq(#ids, 2, "only what fits")
    eq(r.missing, 1, "the rest counted")
end

function T.test_plan_rows_say_pending_while_the_tables_are_empty_and_remember_state()
    local _, DM = load()
    local rows = DM.PlanRows(20, 10)
    eq(rows[1].k, "sec", "a section header")
    assert(rows[2].name:find("pending: data not parsed yet", 1, true), "pending wording like the other planners")
    DM.SetState(20, 10)
    eq(_G.TorporSimCharDB.darkmoon.tickets, 20, "tickets remembered")
    eq(_G.TorporSimCharDB.darkmoon.weeks, 10, "rate remembered")
    DM.SetState(-5, "x")
    eq(_G.TorporSimCharDB.darkmoon.tickets, 20, "junk leaves the stored value")
end

return T