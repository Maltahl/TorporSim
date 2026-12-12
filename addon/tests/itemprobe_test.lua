-- F234: /tsim itemprobe (dev): ask the server for every journal item in batches of 50, each batch waits up to 5 s for
-- ITEM_DATA_LOAD_RESULT (an item still unanswered then counts as loaded if it has a name), and save {build, loaded, refused}.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local timers, requests, names, answer
local function setup()
    Mock.reset()
    _G.TorporSimDB = {}
    timers, requests, names = {}, {}, {}
    answer = function() end -- the fake server: nothing answers unless a test says so
    _G.C_Timer = { After = function(s, fn) timers[#timers + 1] = { s = s, fn = fn } end }
    _G.C_Item = {
        RequestLoadItemDataByID = function(id) requests[#requests + 1] = id; answer(id) end,
        GetItemNameByID = function(id) return names[id] end,
    }
    _G.GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end
    return Mock.load("Diagnostics").Diagnostics
end
local function fire(t) local f = table.remove(timers, 1); assert(f, "a timer"); f.fn() end

function T.test_probe_batches_of_50()
    local D = setup()
    local ids = {}
    for i = 1, 120 do ids[i] = 1000 + i end
    D.ItemProbe(ids)
    eq(#requests, 50, "first batch")
    eq(timers[1].s, 5, "waits 5 s")
    for i = 1, 50 do D.OnItemLoaded(1000 + i, true) end
    eq(#requests, 100, "a fully answered batch starts the next at once")
    fire(); eq(#requests, 100, "the first batch's old timer does nothing")
    fire(); eq(#requests, 120, "timeout starts the third batch")
    fire()
    local r = _G.TorporSimDB.itemProbe
    eq(r.build, "1.60.1.71309"); eq(#r.loaded, 50); eq(#r.refused, 70)
    assert(D.probe == nil, "done")
end

function T.test_probe_timeout_counts_by_name()
    local D = setup()
    names[2] = "Has A Name"
    D.ItemProbe({ 1, 2, 3, 3 })
    eq(#requests, 3, "ids deduplicated")
    D.OnItemLoaded(1, false)
    fire()
    local r = _G.TorporSimDB.itemProbe
    eq(table.concat(r.loaded, ","), "2", "no answer but a name: loaded")
    eq(table.concat(r.refused, ","), "1,3")
end

function T.test_sync_answer_inside_request_counts()
    local D = setup()
    answer = function(id) D.OnItemLoaded(id, true) end -- the event fires inside the request (PATTERNS 4: register first)
    D.ItemProbe({ 7, 8 })
    eq(#_G.TorporSimDB.itemProbe.loaded, 2)
end

function T.test_journal_ids()
    local D = setup()
    local ids = D.JournalItemIDs({ inst = { { b = { { l = { { id = 5 }, { id = 7 } } }, { l = { { id = 5 }, { id = "x" } } } } } } })
    eq(table.concat(ids, ","), "5,7")
    eq(#D.JournalItemIDs(nil), 0)
end

return T
