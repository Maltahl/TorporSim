-- F225 (spec naowh-dungeon-runs.md, "Run sharing (opt-in)"): a finished run as a versioned, checksummed, bounded share string
-- (TSIM-RUN1), a strict decoder, paste-to-compare in the History page / run window, John tools. Pure logic.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local INST = { [1581] = { "The Deadmines", { { 644, "Rhahk'Zor", { 501 } }, { 639, "Edwin VanCleef", { 503 } } } } }
local t
local function setup(o)
    o = o or {}
    Mock.reset()
    t = 5000
    _G.time = function() return t end
    _G.CreateFrame, _G.C_Timer, _G.InCombatLockdown = nil, nil, nil
    _G.UnitName = function() return "Thrall" end
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = { runShare = o.off ~= true } }, {}
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Import", "Tracker", "Tools", "RunShare")
    ns.Instances = INST
    ns.OwnedItems = function() return {} end
    return ns, ns.RunShare
end
-- a finished run as RunCard stores it
local function myRun(o)
    o = o or {}
    return { id = "1581-4000", inst = 1581, title = "The Deadmines", when = 4000, dur = o.dur or 1500, bosses = 2, total = 2, deaths = 3,
        start = 2500, partial = o.partial, splits = { { boss = "Rhahk'Zor", t = 600 }, { boss = "Edwin VanCleef", t = o.dur or 1500 } },
        slots = { { name = "Thrall", class = "SHAMAN", me = true, guild = true }, { name = "Jaina", class = "MAGE", guild = true },
            { name = "Stranger", class = "ROGUE", guild = false }, { name = "Alt|cffff0000Name", class = "PRIEST", guild = false } },
        gold = 99999, mail = "secret", loot = { { id = 1 } } }
end
local function foreign(RS, ns, over)
    local p = { v = 1, i = 1581, s = 3000, d = 1400, k = 2, n = 2, x = 1, f = "Sylvanas", sp = { { 644, 500 }, { 639, 1400 } } }
    for k, v in pairs(over or {}) do if v == false then p[k] = nil else p[k] = v end end
    return ns.PackString("TSIM-RUN1", ns.Json.encode(p))
end

function T.test_setting_declared_off_by_default()
    local ns = setup()
    eq(ns.Settings.Defaults().runShare, false)
    local found
    for _, c in ipairs(ns.Settings.CHECKS) do if c[1] == "runShare" then found = true end end
    assert(found, "a checkbox in Settings")
end

function T.test_share_roundtrip_keeps_splits_and_becomes_compare()
    local ns, RS = setup()
    local s = assert(RS.Encode(myRun()))
    assert(s:find("^TSIM%-RUN1:"), s:sub(1, 20))
    assert(#s <= RS.MAX_STRING)
    local rec = assert(RS.Decode(s))
    eq(rec.inst, 1581); eq(rec.dur, 1500); eq(rec.deaths, 3); eq(rec.from, "Thrall")
    eq(#rec.splits, 2); eq(rec.splits[1].npc, 644); eq(rec.splits[1].t, 600)
    -- importing it sets it as the dungeon's comparison
    local ok, msg = RS.Import(s)
    assert(ok, msg)
    local cmp = RS.Compare(1581)
    assert(cmp and cmp.dur == 1500 and cmp.from == "Thrall")
    local best = RS.Best(1581)
    eq(best.total, 1500); eq(best.splits["Rhahk'Zor"], 600); eq(best.from, "Thrall")
    -- the run window's split text reads it like a best
    eq(ns.Tracker.SplitText("Rhahk'Zor", 560, best), "[" .. ns.Tracker.Clock(560) .. "] Rhahk'Zor (-" .. ns.Tracker.Clock(40) .. ")")
end

function T.test_diff_finish_and_bosses()
    local ns, RS = setup()
    RS.Import(foreign(RS, ns))
    local d = RS.Diff(myRun(), RS.Compare(1581))
    eq(d.finish, 100, "I am 100 s slower")
    eq(d.bosses[1].boss, "Rhahk'Zor"); eq(d.bosses[1].delta, 100); eq(d.bosses[2].delta, 100)
    local rows = RS.Rows(myRun())
    eq(rows.from, "Sylvanas"); assert(rows.head:find("Sylvanas", 1, true))
end

function T.test_privacy_nothing_but_run_facts_and_non_guild_labels()
    local ns, RS = setup()
    local s = assert(RS.Encode(myRun()))
    local json = assert(ns.UnpackString(s, { "TSIM-RUN1" }))
    for _, bad in ipairs({ "Stranger", "Alt", "99999", "secret", "gold", "mail", "loot", "|c" }) do assert(not json:find(bad, 1, true), bad) end
    local rec = RS.Decode(s)
    local labels = {}
    for _, g in ipairs(rec.group) do labels[#labels + 1] = g.label end
    eq(table.concat(labels, ","), "Jaina,Non-guild Rogue,Non-guild Priest", "me is the sender; guild members by name, others by class")
end

function T.test_share_rejects_foreign_encounter_and_over_4h()
    local ns, RS = setup()
    assert(not RS.Decode(foreign(RS, ns, { sp = { { 999, 10 } } })), "encounter of another dungeon")
    assert(not RS.Decode(foreign(RS, ns, { i = 77 })), "unknown instance")
    assert(not RS.Decode(foreign(RS, ns, { d = 4 * 3600 + 1 })), "over 4 h")
    assert(not RS.Decode(foreign(RS, ns, { sp = { { 644, 4 * 3600 + 1 } } })), "split over 4 h")
    assert(not RS.Decode(foreign(RS, ns, { d = 0 })), "zero time")
    assert(not RS.Decode(foreign(RS, ns, { x = -1 })), "negative count")
    assert(not RS.Decode(foreign(RS, ns, { x = 1.5 })), "fractional count")
    assert(not RS.Decode(foreign(RS, ns, { x = 1e10 })), "count over 1e9")
    assert(not RS.Decode(foreign(RS, ns, { f = "" })), "empty sender")
    assert(not RS.Decode(foreign(RS, ns, { f = 5 })), "sender not a string")
    assert(not RS.Decode(foreign(RS, ns, { v = 2 })), "newer version")
    assert(not RS.Decode(foreign(RS, ns, { sp = { { 644, 1 }, { 644, 2 } } })), "same boss twice")
    assert(not RS.Decode(foreign(RS, ns, { k = 3 })), "more kills than bosses")
    assert(RS.Decode(foreign(RS, ns)), "the plain one passes")
end

function T.test_decoder_rejects_malformed_oversize_and_never_evals()
    local ns, RS = setup()
    local good = foreign(RS, ns)
    for _, bad in ipairs({ "", "hello", "TSIM-RUN1:", "TSIM-PLAN1:abc.00000000", good:sub(1, #good - 1), good:gsub("%.%x%x%x%x%x%x%x%x$", ".00000000"),
        good .. "x", string.rep("A", 5000) }) do
        assert(not RS.Decode(bad), tostring(bad):sub(1, 30))
    end
    assert(not RS.Decode(nil)); assert(not RS.Decode({})); assert(not RS.Decode(42))
    local big = {}
    for i = 1, 150 do big[i] = { 644, i } end
    assert(not RS.Decode(foreign(RS, ns, { sp = big })), "value budget / size")
    local deep = ns.PackString("TSIM-RUN1", '{"v":1,"i":1581,"s":3000,"d":1400,"k":2,"n":2,"x":1,"f":"A","sp":[[[644,1]]]}')
    assert(not RS.Decode(deep), "depth over 3")
    local code = ns.PackString("TSIM-RUN1", '{"v":1,"f":"os.exit(1)","i":1581}')
    local called = false
    _G.loadstring, _G.load = function() called = true end, function() called = true end
    RS.Decode(code); RS.Decode(good)
    assert(not called, "no loadstring/load")
    local ok = pcall(RS.Decode, string.rep("[", 3000))
    assert(ok, "never raises")
end

function T.test_encode_refuses_partial_unfinished_and_oversize()
    local ns, RS = setup()
    assert(RS.Encode(myRun({ partial = true })), "a partial run can be shared, flagged")
    local rec = RS.Decode(RS.Encode(myRun({ partial = true })))
    eq(rec.partial, true)
    local r = myRun(); r.dur = 0
    assert(not RS.Encode(r), "no time, nothing to share")
    assert(not RS.Encode(nil)); assert(not RS.Encode({ inst = 5 }))
    local many = myRun(); many.slots = {}
    for i = 1, 40 do many.slots[i] = { name = "G" .. string.rep("x", 30) .. i, class = "MAGE", guild = true } end
    local s = assert(RS.Encode(many)); assert(#s <= RS.MAX_STRING)
    assert(#RS.Decode(s).group <= 10)
end

function T.test_import_keeps_last_10_and_reimport_replaces()
    local ns, RS = setup()
    for i = 1, 12 do assert(RS.Import(foreign(RS, ns, { s = 3000 + i }))) end
    eq(#RS.Imports(), 10)
    RS.Import(foreign(RS, ns, { s = 3012, d = 1000 }))
    eq(#RS.Imports(), 10, "same (instance, start, sender) replaces")
    eq(RS.Compare(1581).dur, 1000)
    eq(RS.Imports()[1].start, 3012, "newest first")
end

function T.test_compare_falls_back_to_best_when_deleted_or_off()
    local ns, RS = setup()
    RS.Import(foreign(RS, ns))
    assert(RS.Best(1581))
    ns.Settings.Set("runShare", false)
    assert(RS.Best(1581) == nil and RS.Compare(1581) == nil, "off: bests again")
    ns.Settings.Set("runShare", true)
    assert(RS.Best(1581))
    RS.Delete(1581, 3000, "Sylvanas")
    assert(RS.Best(1581) == nil and #RS.Imports() == 0, "deleted: bests again")
end

function T.test_import_refused_when_off_in_combat_and_says_why()
    local ns, RS = setup({ off = true })
    local ok, msg = RS.Import(foreign(RS, ns))
    assert(not ok and type(msg) == "string" and msg ~= "")
    ns.Settings.Set("runShare", true)
    _G.InCombatLockdown = function() return true end
    ok = RS.Import(foreign(RS, ns)); assert(not ok, "no import in combat")
    _G.InCombatLockdown = function() return false end
    ok, msg = RS.Import("TSIM-RUN1:garbage"); assert(not ok and msg)
    eq(#RS.Imports(), 0, "nothing stored on refusal")
end

function T.test_paste_box_routes_run_strings()
    local ns, RS = setup()
    local ok, msg = ns.ImportPlan(foreign(RS, ns))
    assert(ok, msg)
    assert(RS.Compare(1581))
end

function T.test_run_window_compares_to_import_instead_of_best()
    local ns, RS = setup()
    local TR = ns.Tracker
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    RS.Import(foreign(RS, ns))
    local r = TR.Enter()
    t = 5100; TR.OnEvent("PLAYER_REGEN_DISABLED")
    t = 5600; TR.OnEvent("ENCOUNTER_END", 1, "Rhahk'Zor", 1, 5, 1)
    local joined = {}
    for _, l in ipairs(TR.Lines()) do joined[#joined + 1] = l[1] end
    joined = table.concat(joined, "\n")
    assert(joined:find("Sylvanas", 1, true), joined)
    assert(joined:find("Rhahk'Zor (+" .. TR.Clock(0), 1, true) or joined:find("Rhahk'Zor (-", 1, true) or joined:find("Rhahk'Zor (+", 1, true), joined)
end

function T.test_john_tools_registered_safe_and_work()
    local ns, RS = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "runshare.list", "runshare.compare", "runshare.set_enabled", "runshare.forget" }) do
        local d = TL.reg[n]; assert(d, n)
        assert(d.kind == "read" or d.kind == "action", n .. " is never protected")
    end
    assert(not TL.reg["runshare.import"] and not TL.reg["runshare.string"], "no tool imports or hands out strings: paste and copy are the player's")
    RS.Import(foreign(RS, ns))
    local r = TL.Call("runshare.list", {})
    assert(r and r.r and #r.r.runs == 1 and r.r.runs[1].from == "Sylvanas", tostring(r and r.err))
    assert(TL.Call("runshare.set_enabled", { on = false }).ok ~= false)
    eq(ns.Settings.Get("runShare"), false)
    TL.Call("runshare.set_enabled", { on = true })
    assert(TL.Call("runshare.forget", { inst = 1581 }))
    eq(#RS.Imports(), 0)
end

return T
