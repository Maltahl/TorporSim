-- 4.20.1 "Scan server" (ItemScan.lua): a throttled walk over every item id, records to TorporSimDB.itemScan, a diff against the
-- previous scan, recipe reagents from the open profession window, progress in the AH scan bar, resumable after /reload.
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local KEEP = { "GetTime", "time", "InCombatLockdown", "C_Timer", "C_Item", "C_TooltipInfo", "print" }
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock, requests, exists, info, combat
local function setup(maxId, keepDB)
    local db = keepDB and _G.TorporSimDB
    Mock.reset()
    _G.TorporSimDB = db or {}
    clock, requests, combat = 100, {}, false
    exists = { [2] = true, [5] = true, [7] = true }
    info = {
        [2] = { "Linen Cloth", 1, 5, 0, "INVTYPE_NON_EQUIP_IGNORE", 13, 7, 5 },
        [5] = { "Worn Mail", 2, 20, 15, "INVTYPE_CHEST", 104, 4, 3 },
        [7] = { "Old Blade", 1, 3, 1, "INVTYPE_WEAPON", 30, 2, 7 },
    }
    _G.GetTime = function() return clock end
    _G.time = function() return 1765000000 + clock end
    _G.InCombatLockdown = function() return combat end
    _G.C_Timer = { After = function() end }
    _G.C_Item = {
        DoesItemExistByID = function(id) return exists[id] or false end,
        IsItemDataCachedByID = function() return false end,
        RequestLoadItemDataByID = function(id) requests[#requests + 1] = id end,
        GetItemInfo = function(id)
            local r = info[id]
            if not r then return nil end
            return r[1], "|cff9d9d9d|Hitem:" .. id .. "|h[" .. r[1] .. "]|h|r", r[2], r[3], r[4], "Armor", "Mail", 1, r[5], 1, r[6], r[7], r[8]
        end,
        GetItemStats = function(link) if link:find("item:5|") then return { ITEM_MOD_STAMINA_SHORT = 4, RESISTANCE0_NAME = 66 } end return {} end,
    }
    _G.C_TooltipInfo = { GetItemByID = function(id)
        local r = info[id]
        if not r then return nil end
        return { lines = { { leftText = r[1] }, { leftText = "Chest", rightText = "Mail" }, { leftText = "66 Armor" },
            { leftText = "|cff00ff00Equip: Restores 2 mana per 5 sec.|r" }, { leftText = "Durability 55 / 55" },
            { leftText = "Requires Level 15" }, { leftText = "", price = 104 } } }
    end }
    local ns = Mock.load("AH", "ItemScan", "Tools")
    ns.ItemScan.MAX_ID = maxId or 10
    return ns.ItemScan, ns
end
local function run(I, secs, dt)
    dt = dt or 0.05
    for _ = 1, math.floor(secs / dt + 0.5) do clock = clock + dt; I.Tick(dt) end
end
local function counted(I) local r = _G.TorporSimDB.itemScan.run; while r.cnext <= r.max do I.Tick(0) end end -- the count phase (no requests)
local function answerAll(I) local l = {}; for _, id in ipairs(requests) do l[#l + 1] = id end; for _, id in ipairs(l) do I.OnLoaded(id, info[id] ~= nil) end end

function T.test_max_id_covers_the_addon_data_with_margin()
    local f = assert(io.open(here .. "/../../site/data/items.json"))
    local s = f:read("*a"); f:close()
    local top = 0
    for id in s:gmatch('"(%d+)":{"name"') do top = math.max(top, tonumber(id)) end
    assert(top > 200000, "parsed items.json ids: " .. top)
    local I = setup()
    eq(I.MAX_ID, 10, "test override")
    assert(I.DATA_MAX >= top + 10000, "MAX_ID " .. I.DATA_MAX .. " needs margin over the top data id " .. top)
end

function T.test_walk_requests_only_existing_items_and_saves_compact_records()
    local I = setup()
    I.Start(); counted(I)
    run(I, 1)
    eq(table.concat(requests, ","), "2,5,7", "only ids the client knows")
    answerAll(I)
    run(I, 0.1)
    local d = _G.TorporSimDB.itemScan
    eq(d.run, nil, "done")
    assert(d.at, "finish time")
    eq(d.items[5], "Worn Mail\t2\t20\t15\t4\t3\tCHEST\t104\tRESISTANCE0_NAME=66,STAMINA=4\tChest [Mail]\t66 Armor\tEquip: Restores 2 mana per 5 sec.",
        "name q ilvl req class sub slot sell stats, then the tooltip lines without name/durability/level/sell price")
    eq(d.items[2]:sub(1, 13), "Linen Cloth\t1", "record 2")
    eq(next(d.changed), nil, "the first scan marks nothing")
    eq(d.n, 3, "item count")
end

-- review 4.20.1 r1: the server refuses a part holding a control character (and TorporSync then never sends that scan), and a line cut
-- inside a UTF-8 character makes TorporSim.lua invalid UTF-8, which TorporSync cannot read at all (scan, prices, farms, alerts)
function T.test_records_hold_no_control_characters_and_cut_lines_stay_valid_utf8()
    local I = setup()
    local long = string.rep("a", I.LINE_MAX - 1) .. "\195\169tail" -- "é" across the cut
    info[5][1] = "Worn\1Mail\127"
    local tip = _G.C_TooltipInfo.GetItemByID
    _G.C_TooltipInfo.GetItemByID = function(id) local d = tip(id); if d then d.lines[#d.lines + 1] = { leftText = long }; d.lines[#d.lines + 1] = { leftText = "Ends in caf\195\169" } end; return d end
    local rec = I.Record(5)
    assert(not rec:find("[%z\1-\8\10-\31\127]"), "no control character but the tab: " .. rec:gsub("%c", "?"))
    assert(rec:find("Worn Mail", 1, true), rec)
    local f = {}; for x in (rec .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = x end
    eq(f[#f - 1], string.rep("a", I.LINE_MAX - 1), "the cut drops the half character")
    eq(f[#f], "Ends in caf\195\169", "a whole character at the end of an uncut line stays")
    local a = string.rep("a", I.LINE_MAX - 2)
    eq(I.Cut(a .. "\226\130\172x"), a, "3-byte character cut after 2 bytes")
    eq(I.Cut(a .. "a\240\159\152\128"), a .. "a", "4-byte character cut after 1 byte")
    eq(I.Cut(string.rep("a", I.LINE_MAX - 4) .. "\240\159\152\128x"), string.rep("a", I.LINE_MAX - 4) .. "\240\159\152\128", "a whole 4-byte character at the cut stays")
end

function T.test_governor_caps_rate_and_in_flight_and_slows_on_slow_frames()
    local I = setup(100000)
    for i = 1, 100000 do exists[i] = true end
    I.Start(); counted(I)
    run(I, 0.5, 0.05)
    assert(#requests >= I.RATE * 0.5 - 2 and #requests <= I.RATE * 0.5 + 1, "about RATE per second: " .. #requests)
    local n = #requests
    run(I, 2, 0.5) -- slow frames (2 fps): a quarter of the rate, never above the in-flight cap
    assert(#requests - n <= I.RATE * 2 / 4 + 1, "slowed: " .. (#requests - n))
    assert(I.nwait <= I.INFLIGHT, "in flight capped")
    clock = clock + 1; I.Tick(10) -- a 10 s hitch never bursts
    assert(I.nwait <= I.INFLIGHT, "no burst after a hitch")
end

function T.test_progress_counts_known_items_first_then_shows_real_percent_and_time_left()
    local I = setup(100000)
    for i = 1, 400 do exists[i] = true end -- 400 known ids among 100,000
    I.Start()
    I.Tick(0.05)
    local p = I.Progress()
    assert(p.text:find("Counting"), "first the count: " .. p.text); eq(p.pulse, true)
    run(I, 3)
    eq(_G.TorporSimDB.itemScan.run.total, 400, "known ids counted")
    answerAll(I); requests = {}
    run(I, 6); answerAll(I)
    p = I.Progress()
    local r = _G.TorporSimDB.itemScan.run
    assert(math.abs(p.frac - r.done / 400) < 1e-9 and r.done > 100 and r.done < 400, "percent of known items: " .. r.done)
    assert(p.text:find("left"), "time left: " .. p.text)
end

function T.test_pauses_in_combat_and_on_request()
    local I = setup()
    I.Start(); counted(I)
    combat = true
    run(I, 1)
    eq(#requests, 0, "nothing in combat")
    assert(I.Progress().text:find("combat"), "the bar says why")
    combat = false
    I.TogglePause()
    run(I, 1)
    eq(#requests, 0, "paused")
    assert(I.Progress().text:find("paused"), "paused text")
    I.TogglePause()
    run(I, 1)
    eq(#requests, 3, "resumed")
end

function T.test_timeout_reads_the_item_anyway()
    local I = setup()
    I.Start(); counted(I)
    run(I, 0.2)
    run(I, I.WAIT + 0.5) -- the server never answers: read what the client has
    eq(_G.TorporSimDB.itemScan.run, nil, "finished")
    eq(_G.TorporSimDB.itemScan.n, 3)
end

function T.test_resumes_after_reload_from_saved_position()
    local I = setup(100000)
    for i = 1, 100000 do exists[i] = true end
    I.Start(); counted(I)
    run(I, 2)
    local nx = _G.TorporSimDB.itemScan.run.next
    assert(nx > 50, "walked: " .. nx)
    I = setup(100000, true) -- /reload: same SavedVariables, a fresh module
    for i = 1, 100000 do exists[i] = true end
    I.OnEvent("PLAYER_ENTERING_WORLD", false, true)
    run(I, 1)
    eq(#requests, 0, "waits a few seconds after the loading screen")
    run(I, I.SETTLE + 1)
    assert(requests[1] < nx, "the unanswered ids first: " .. requests[1] .. " vs " .. nx)
    answerAll(I); run(I, 3)
    assert(_G.TorporSimDB.itemScan.run.next > nx, "then on from the saved place")
end

function T.test_reload_asks_again_exactly_the_unanswered_items_on_sparse_ids()
    local I = setup(100000)
    for i = 1, 100000, 50 do exists[i] = true end -- sparse: one known id in 50
    I.Start(); counted(I)
    run(I, 0.5) -- ~20 asked, none answered
    local asked = {}
    for _, id in ipairs(requests) do asked[id] = true end
    local nx, done = _G.TorporSimDB.itemScan.run.next, _G.TorporSimDB.itemScan.run.done
    I = setup(100000, true)
    for i = 1, 100000, 50 do exists[i] = true end
    I.OnEvent("PLAYER_ENTERING_WORLD", false, true) -- /reload
    run(I, I.SETTLE + 1)
    for id in pairs(asked) do local again = false; for _, r in ipairs(requests) do if r == id then again = true end end; assert(again, "unanswered " .. id .. " asked again") end
    eq(_G.TorporSimDB.itemScan.run.done, done, "no drift in done")
    assert(_G.TorporSimDB.itemScan.run.next >= nx, "the walk goes on from where it was")
    local n = #requests
    I.OnEvent("PLAYER_ENTERING_WORLD", false, false) -- a plain loading screen: nothing re-asked
    run(I, I.SETTLE + 0.1)
    assert(#requests > n, "walk continues")
end

function T.test_a_stopped_run_keeps_its_changes_for_the_next_scan()
    local I = setup()
    _G.TorporSimDB.itemScan = { v = 1, at = 5, items = { [2] = "old linen" }, changed = {}, recipes = {} }
    I.Start(); counted(I); run(I, 0.2)
    I.OnLoaded(2, true)
    I.Stop()
    I.Start(); counted(I); run(I, 0.5); answerAll(I); run(I, 0.1)
    eq(_G.TorporSimDB.itemScan.changed[2], "old linen", "the change seen before Stop is still flagged")
end

function T.test_diff_marks_changed_and_new_items_against_the_previous_scan()
    local I = setup()
    local d = { v = 1, at = 5, items = { [2] = "old linen", [7] = nil }, changed = {}, recipes = {} }
    _G.TorporSimDB.itemScan = d
    I.Start(); counted(I)
    run(I, 0.5); answerAll(I); run(I, 0.1)
    d = _G.TorporSimDB.itemScan
    eq(d.changed[2], "old linen", "changed: the previous record kept")
    eq(d.changed[7], "", "new since the last scan")
    eq(d.prevAt, 5)
    I.Start(); counted(I); run(I, 0.5); answerAll(I); run(I, 0.1)
    eq(next(_G.TorporSimDB.itemScan.changed), nil, "a second identical scan changes nothing")
end

function T.test_secret_or_missing_names_are_not_saved()
    local I = setup()
    info[5][1] = Mock.SECRET
    I.Start(); counted(I); run(I, 0.5); answerAll(I); run(I, 0.1)
    eq(_G.TorporSimDB.itemScan.items[5], nil, "secret name: no record")
    eq(_G.TorporSimDB.itemScan.n, 2)
end

function T.test_stop_keeps_what_was_read()
    local I = setup()
    I.Start(); counted(I); run(I, 0.5)
    I.OnLoaded(2, true)
    I.Stop()
    local d = _G.TorporSimDB.itemScan
    eq(d.run, nil); assert(d.items[2], "kept"); eq(d.at, nil, "an unfinished scan is not a dump")
    run(I, 1); eq(#requests, 3, "nothing after stop")
end

function T.test_recipes_from_the_open_profession_window()
    local I, ns = setup()
    local rows = { { recipeID = 3275, name = "Linen Bandage", itemId = 1251, made = 1, reagents = { { id = 2589, need = 1 } } } }
    ns.Compat.TradeSkill = function() return { prof = "First Aid", rows = rows } end
    eq(I.ReadRecipes(), 1)
    eq(_G.TorporSimDB.itemScan.recipes[3275], "1251*1:2589*1:Linen Bandage")
    rows[1].reagents[1].need = 2 -- a hotfix
    I.ReadRecipes()
    eq(_G.TorporSimDB.itemScan.rchanged[3275], "1251*1:2589*1:Linen Bandage", "the old recipe kept as changed")
    eq(_G.TorporSimDB.itemScan.recipes[3275], "1251*1:2589*2:Linen Bandage")
    ns.Compat.TradeSkill = function() return nil end
    eq(I.ReadRecipes(), 0, "no window open")
end

function T.test_progress_shows_in_the_ah_scan_bar_with_pause_and_stop()
    local I, ns = setup()
    eq(ns.AH.Progress(), nil, "nothing running")
    I.Start(); counted(I); run(I, 0.2)
    local p = ns.AH.Progress()
    assert(p and p.text:find("Scanning server items"), "item scan in the AH bar: " .. tostring(p and p.text))
    eq(p.cancel, true); eq(p.onCancel, I.Stop); eq(p.onPause, I.TogglePause)
    p.onPause(); assert(ns.AH.Progress().paused, "paused flag for the button label")
    p.onCancel(); assert(ns.AH.Progress() == nil or ns.AH.Progress().text:find("stopped"), "stopped")
end

function T.test_slash_and_john_status()
    local I, ns = setup()
    local out, keep = {}, _G.print
    _G.print = function(s) out[#out + 1] = s end
    I.Command("")
    assert(_G.TorporSimDB.itemScan.run, "/tsim items starts")
    I.Command("pause"); eq(_G.TorporSimDB.itemScan.run.paused, true)
    I.Command("stop"); eq(_G.TorporSimDB.itemScan.run, nil)
    _G.print = keep
    local r = ns.Tools.Call("items.scan_status", {}).r
    eq(r.running, false)
    assert(out[1]:find("server scan started"), "says it started")
end

-- later test files share _G: put back every client global these tests replace
local saved = {}
for _, k in ipairs(KEEP) do saved[k] = _G[k] end
for name, fn in pairs(T) do
    T[name] = function() local ok, e = pcall(fn); for _, k in ipairs(KEEP) do _G[k] = saved[k] end; _G.TorporSimDB = nil; if not ok then error(e, 0) end end
end
return T
