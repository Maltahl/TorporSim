-- Guide.lua: TSIM-GUIDE1 decode (crc, caps), the /tsim import dispatch, the guide runner (auto-advance rules, manual next/back,
-- history, /reload persistence) and the pin (through the Pin.lua arbiter: the game's own pin, mirrored to TomTom when loaded).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local printed, calls, world

local function setup(o)
    o = o or {}
    Mock.reset()
    printed, calls = {}, { native = {}, tomtom = {}, removed = {}, cleared = 0 }
    world = { quests = {}, log = {}, objectives = {}, items = {}, map = 1429, x = 10, y = 10 }
    _G.print = function(s) printed[#printed + 1] = tostring(s) end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return world.quests[q] or false end,
        GetLogIndexForQuestID = function(q) return world.log[q] and 1 or nil end,
        GetQuestObjectives = function(q) return world.objectives[q] or {} end }
    _G.GetItemCount = function(i) return world.items[i] or 0 end
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { m = m, x = x, y = y } end }
    _G.C_Map = { SetUserWaypoint = function(p) calls.native[#calls.native + 1] = p end,
        ClearUserWaypoint = function() calls.cleared = calls.cleared + 1 end,
        GetBestMapForUnit = function() return world.map end,
        GetPlayerMapPosition = function() return { GetXY = function() return world.x / 100, world.y / 100 end } end }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.TomTom = nil
    if o.tomtom then
        _G.TomTom = { AddWaypoint = function(self, m, x, y, opts) calls.tomtom[#calls.tomtom + 1] = { m = m, x = x, y = y, title = opts.title }; return #calls.tomtom end,
            RemoveWaypoint = function(self, uid) calls.removed[#calls.removed + 1] = uid end }
    end
    _G.C_Timer = nil
    _G.SlashCmdList = {}
    if o.keepdb then _G.TorporSimDB = o.keepdb end
    return Mock.load("Json", "Settings", "Export", "Import", "Attune", "Way", "Pin", "Guide")
end

local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print = p
    for _, k in ipairs({ "TomTom", "UiMapPoint", "C_Map", "C_SuperTrack", "C_QuestLog", "InCombatLockdown", "C_Timer" }) do _G[k] = nil end
    assert(ok, err)
end end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function guideString(ns, g) return ns.PackString("TSIM-GUIDE1", ns.Json.encode(g)) end
local STEPS = {
    { t = "go", text = "Walk to Goldshire", zone = "Elwynn Forest", x = 42.1, y = 65.8 },
    { t = "accept", text = "Take Wolves Across the Border", zone = "Elwynn Forest", x = 40, y = 66, npc = "Marshal McBride", quest = 33 },
    { t = "kill", text = "Kill 8 Young Wolves", zone = "Elwynn Forest", x = 38, y = 60, npc = "Young Wolf", n = 8, quest = 33 },
    { t = "loot", text = "Get 4 Linen Cloth", item = 2589, n = 4 },
    { t = "turnin", text = "Hand in", zone = "Elwynn Forest", x = 40, y = 66, npc = "Marshal McBride", quest = 33 },
    { t = "note", text = "You are done" },
}
local function sample(ns) return guideString(ns, { title = "Wolves", steps = STEPS }) end

T.test_decode_ok_and_fields = wrap(function()
    local ns = setup()
    local g, err = ns.Guide.Decode(sample(ns))
    assert(g, err)
    eq(g.title, "Wolves"); eq(#g.steps, 6); eq(g.steps[2].quest, 33); eq(g.steps[3].n, 8); eq(g.steps[4].item, 2589)
    eq(g.steps[1].x, 42.1)
end)

T.test_decode_rejects_bad_crc_prefix_and_shapes = wrap(function()
    local ns = setup()
    local good = sample(ns)
    local flipped = good:gsub("%.(%x)", function(c) return "." .. (c == "0" and "1" or "0") end)
    for _, bad in ipairs({ "", "hello", flipped, good:sub(1, 40), "TSIM-PLAN1:e30=.00000000", ns.PackString("TSIM-GUIDE1", "{}"),
        ns.PackString("TSIM-GUIDE1", '{"title":"x","steps":[]}'), ns.PackString("TSIM-GUIDE1", "[1,2"),
        ns.PackString("TSIM-GUIDE1", '{"title":"x","steps":[{"t":"fly","text":"a"}]}') }) do
        local g, err = ns.Guide.Decode(bad)
        assert(g == nil and type(err) == "string" and #err > 5, tostring(bad))
    end
    assert(not ns.Guide.Decode(nil) and not ns.Guide.Decode({}))
end)

-- the optional level-40 mount gold step (owner 2026-12-11): kept by default, left out when "Mount gold farm" is off or GetMoney() covers it
T.test_mount_farm_step_optional = wrap(function()
    local ns = setup()
    local steps = { { t = "note", text = "Gold: optional farm for your mount", opt = "mountFarm", need = 1000000 }, { t = "go", text = "Go on", zone = "Wetlands", x = 10, y = 10 } }
    _G.GetMoney = function() return 50000 end
    local g = ns.Guide.Decode(guideString(ns, { title = "t", steps = steps }))
    eq(#g.steps, 2, "on by default and short of gold: the farm step stays"); eq(g.steps[1].opt, "mountFarm"); eq(g.steps[1].need, 1000000)
    _G.GetMoney = function() return 1000000 end
    eq(#ns.Guide.Decode(guideString(ns, { title = "t", steps = steps })).steps, 1, "enough gold: skipped")
    _G.GetMoney = function() return 0 end
    ns.Settings.Set("mountFarm", false)
    g = ns.Guide.Decode(guideString(ns, { title = "t", steps = steps }))
    eq(#g.steps, 1, "option off: skipped"); eq(g.steps[1].text, "Go on")
    ns.Settings.Set("mountFarm", true)
    eq(#ns.Guide.Decode(guideString(ns, { title = "t", steps = steps })).steps, 2, "option back on")
    -- decided again while the guide runs: gold earned (or the option turned off) after the import completes the step
    local farm = ns.Guide.Decode(guideString(ns, { title = "t", steps = steps })).steps[1]
    _G.GetMoney = function() return 0 end
    eq(ns.Guide.StepDone(farm, {}), false)
    _G.GetMoney = function() return 1000000 end
    eq(ns.Guide.StepDone(farm, {}), true, "enough gold now: the farm step is done")
    -- a guide of only the farm step still imports
    eq(#ns.Guide.Decode(guideString(ns, { title = "t", steps = { steps[1] } })).steps, 1)
end)

-- the epic mount steps: the plan on by default (epicFarm), fund steps only with epicSave, the save-or-wait question never (the setting is the choice)
T.test_epic_mount_steps_optional = wrap(function()
    local ns = setup()
    local steps = { { t = "note", text = "Choose: save now or wait", opt = "epicChoice", need = 10000000 }, { t = "note", text = "Epic fund 1/4", opt = "epicSave", need = 10000000 },
        { t = "note", text = "Epic mount plan", opt = "epicFarm", need = 10000000 }, { t = "go", text = "Go on", zone = "Wetlands", x = 10, y = 10 } }
    _G.GetMoney = function() return 0 end
    local function texts() local o = {} for _, st in ipairs(ns.Guide.Decode(guideString(ns, { title = "t", steps = steps })).steps) do o[#o + 1] = st.text end return table.concat(o, "|") end
    eq(texts(), "Epic fund 1/4|Epic mount plan|Go on", "default: what the site sent (it sends fund steps only with Save now); never the question")
    ns.Settings.Set("epicSave", false)
    eq(texts(), "Epic mount plan|Go on", "fund steps off in the addon")
    ns.Settings.Set("epicSave", true)
    ns.Settings.Set("epicFarm", false)
    eq(texts(), "Epic fund 1/4|Go on", "plan off")
    _G.GetMoney = function() return 10000000 end
    eq(texts(), "Go on", "the gold is there: all out")
    ns.Settings.Set("epicFarm", true)
    _G.GetMoney = function() return 0 end
    eq(#ns.Guide.Decode(guideString(ns, { title = "t", steps = { steps[1], { t = "go", text = "x" } } })).steps, 1, "the question alone never imports as the only step")
end)

-- the level-1 mount question never imports; mount fund steps 1-40 follow the mountSave setting and leave when the riding gold is there
T.test_mount_fund_steps_optional = wrap(function()
    local ns = setup()
    local steps = { { t = "note", text = "Choose: save for the level-40 mount", opt = "mountChoice", need = 900000 }, { t = "note", text = "Mount fund 1/4", opt = "mountSave", need = 900000 },
        { t = "go", text = "Go on", zone = "Elwynn Forest", x = 10, y = 10 } }
    _G.GetMoney = function() return 0 end
    local function texts() local o = {} for _, st in ipairs(ns.Guide.Decode(guideString(ns, { title = "t", steps = steps })).steps) do o[#o + 1] = st.text end return table.concat(o, "|") end
    eq(texts(), "Mount fund 1/4|Go on", "default: fund steps as sent; never the question")
    ns.Settings.Set("mountSave", false)
    eq(texts(), "Go on", "fund steps off in the addon")
    ns.Settings.Set("mountSave", true)
    _G.GetMoney = function() return 900000 end
    eq(texts(), "Go on", "the riding gold is there")
    _G.GetMoney = function() return 0 end
end)

T.test_decode_caps_and_cleaning = wrap(function()
    local ns = setup()
    local many = {}
    for i = 1, 90 do many[i] = { t = "go", text = "step " .. i, zone = "Elwynn Forest", x = 10, y = 10 } end
    local g = ns.Guide.Decode(guideString(ns, { title = ("T"):rep(300), steps = many }))
    eq(#g.steps, ns.Guide.MAX_STEPS); assert(#g.title <= 80)
    g = ns.Guide.Decode(guideString(ns, { title = "t", steps = { { t = "go", text = ("x"):rep(900) .. "|cffff0000", zone = "Z", x = 250, y = -3, n = 1e9, quest = -4 },
        { t = "kill", text = "ok|r", item = ("i"):rep(200), npc = ("n"):rep(200), x = "7", y = 7 } } }))
    assert(#g.steps[1].text <= 200, "text cut")
    eq(g.steps[1].x, nil, "x out of the map is dropped, step has no waypoint"); eq(g.steps[1].y, nil)
    eq(g.steps[1].n, nil); eq(g.steps[1].quest, nil)
    eq(g.steps[2].text, "ok||r", "pipes escaped so pasted text cannot draw colours")
    assert(g.steps[2].item == nil or #g.steps[2].item <= 48); assert(#g.steps[2].npc <= 48)
    eq(g.steps[2].x, nil, "string coordinates are not numbers")
    -- too long a string
    local big = guideString(ns, { title = "t", steps = { { t = "note", text = ("a"):rep(150) } } }) .. ("0"):rep(20000)
    assert(not ns.Guide.Decode(big))
end)

T.test_import_dispatch_via_tsim_import = wrap(function()
    local ns = setup()
    local ok, msg = ns.ImportPlan(sample(ns))
    assert(ok, msg)
    assert(msg:find("Wolves", 1, true) and msg:find("6", 1, true), msg)
    eq(ns.Guide.Active().title, "Wolves"); eq(ns.Guide.Active().i, 1)
    local bad, m2 = ns.ImportPlan("TSIM-GUIDE1:!!!.00000000")
    eq(bad, false); assert(type(m2) == "string")
    eq(ns.Guide.Active().title, "Wolves", "bad import keeps the running guide")
    -- plans still import
    assert(not ns.ImportPlan("TSIM-PLAN1:e30=.00000000"))
end)

T.test_pin_native_first_step_and_tomtom_when_loaded = wrap(function()
    local ns = setup()
    ns.Guide.Import(sample(ns))
    eq(#calls.native, 1); assert(math.abs(calls.native[1].x - 0.421) < 1e-9); eq(calls.native[1].m, 1429, "Elwynn Forest map from its name")
    -- TomTom present: the game's pin, mirrored once to TomTom (the arbiter's single mirror)
    local ns2 = setup({ tomtom = true })
    ns2.Guide.Import(sample(ns2))
    eq(#calls.tomtom, 1); eq(#calls.native, 1); assert(calls.tomtom[1].title:find("Walk to Goldshire", 1, true))
    eq(ns2.Pin.Owner(), "guide")
    ns2.Guide.Next()
    eq(#calls.removed, 1, "old TomTom waypoint removed"); eq(#calls.tomtom, 2)
    -- no coordinates on a step: no pin, the mirror goes too, nothing breaks
    ns2.Guide.Goto(6)
    eq(#calls.tomtom, 2); eq(#calls.removed, 2); eq(ns2.Pin.Owner(), nil)
    -- combat: pin waits for the end of combat
    local ns3 = setup({ combat = true })
    ns3.Guide.Import(sample(ns3))
    eq(#calls.native, 0)
    _G.InCombatLockdown = function() return false end
    ns3.Guide.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#calls.native, 1)
end)

T.test_step_done_rules = wrap(function()
    local ns = setup()
    local G = ns.Guide
    local env = { map = 1429, x = 10, y = 10, inLog = function() return false end, flagged = function() return false end,
        objective = function() return nil end, count = function() return 0 end }
    local go, accept, kill, loot, turnin, note = STEPS[1], STEPS[2], STEPS[3], STEPS[4], STEPS[5], STEPS[6]
    -- the runner works on cleaned steps: map filled from the zone name
    local g = G.Decode(sample(ns)); go, accept, kill, loot, turnin, note = g.steps[1], g.steps[2], g.steps[3], g.steps[4], g.steps[5], g.steps[6]
    -- go: distance
    eq(G.StepDone(go, env), false, "far away")
    env.x, env.y = 42.0, 65.5
    eq(G.StepDone(go, env), true, "arrived")
    env.map = 1428; eq(G.StepDone(go, env), false, "same coordinates on another map")
    env.map = 1429
    -- accept: the event, or already in the log, or done earlier
    env.x, env.y = 10, 10
    eq(G.StepDone(accept, env), false)
    env.accepted = 33; eq(G.StepDone(accept, env), true, "QUEST_ACCEPTED"); env.accepted = 99; eq(G.StepDone(accept, env), false, "another quest")
    env.accepted = nil; env.inLog = function(q) return q == 33 end; eq(G.StepDone(accept, env), true, "already in the log")
    env.inLog = function() return false end
    -- kill: objective counts (7/8 is not enough)
    env.objective = function() return { fulfilled = 7, required = 8 } end; eq(G.StepDone(kill, env), false)
    env.objective = function() return { fulfilled = 8, required = 8 } end; eq(G.StepDone(kill, env), true, "objective done")
    -- loot: item count reached
    env.count = function() return 3 end; eq(G.StepDone(loot, env), false)
    env.count = function(i) return i == 2589 and 4 or 0 end; eq(G.StepDone(loot, env), true, "4 Linen Cloth")
    -- turn in: the event, or flagged complete
    eq(G.StepDone(turnin, env), false)
    env.turnedIn = 33; eq(G.StepDone(turnin, env), true, "QUEST_TURNED_IN")
    env.turnedIn = nil; env.flagged = function(q) return q == 33 end; eq(G.StepDone(turnin, env), true)
    -- a note never completes by itself
    eq(G.StepDone(note, env), false)
    -- a go step without coordinates never completes by itself
    eq(G.StepDone({ t = "go", text = "somewhere" }, env), false)
end)

T.test_auto_advance_through_events = wrap(function()
    local ns = setup()
    local G = ns.Guide
    G.Import(sample(ns))
    -- arrival
    eq(G.Active().i, 1)
    world.x, world.y = 42.1, 65.8
    G.Tick()
    eq(G.Active().i, 2, "arrived at Goldshire")
    -- QUEST_ACCEPTED (Classic passes index, id; Mainline only the id)
    G.OnEvent("QUEST_ACCEPTED", 5, 33)
    eq(G.Active().i, 3)
    -- objective updates
    world.objectives[33] = { { text = "Young Wolf slain: 5/8", numFulfilled = 5, numRequired = 8, finished = false } }
    G.OnEvent("QUEST_LOG_UPDATE"); G.Flush()
    eq(G.Active().i, 3)
    world.objectives[33] = { { text = "Young Wolf slain: 8/8", numFulfilled = 8, numRequired = 8, finished = true } }
    G.OnEvent("QUEST_LOG_UPDATE"); G.Flush()
    eq(G.Active().i, 4, "kills done")
    -- items: BAG_UPDATE is throttled (one check, later)
    world.items[2589] = 4
    G.OnEvent("BAG_UPDATE"); G.OnEvent("BAG_UPDATE"); G.OnEvent("BAG_UPDATE")
    G.Flush()
    eq(G.Active().i, 5, "4 linen cloth in the bags")
    G.OnEvent("QUEST_TURNED_IN", 33, 100, 20)
    eq(G.Active().i, 6, "turned in")
    -- the note is manual; the last step finishes the guide
    G.Next()
    eq(G.Active(), nil, "guide finished")
    eq(#G.History(), 1); eq(G.History()[1].done, true)
    eq(calls.cleared > 0, true, "pin cleared at the end")
end)

T.test_one_event_advances_one_step_only = wrap(function()
    local ns = setup()
    local G = ns.Guide
    G.Import(guideString(ns, { title = "t", steps = { { t = "accept", text = "a", quest = 5 }, { t = "accept", text = "b", quest = 5 }, { t = "note", text = "c" } } }))
    G.OnEvent("QUEST_ACCEPTED", 5)
    eq(G.Active().i, 2, "the event is used up by the first step")
    world.log[5] = true; G.OnEvent("QUEST_LOG_UPDATE"); G.Flush()
    eq(G.Active().i, 3, "the second step sees the quest in the log")
    G.Back(); eq(G.Active().i, 2)
    G.Back(); G.Back(); eq(G.Active().i, 1, "back stops at the first step")
end)

T.test_manual_next_back_goto = wrap(function()
    local ns = setup()
    local G = ns.Guide
    G.Import(sample(ns))
    G.Next(); eq(G.Active().i, 2)
    G.Back(); eq(G.Active().i, 1)
    G.Goto(4); eq(G.Active().i, 4)
    G.Goto(99); eq(G.Active().i, 4, "out of range ignored")
    eq(G.Step().t, "loot")
end)

T.test_one_active_guide_and_five_in_history_and_resume = wrap(function()
    local ns = setup()
    local G = ns.Guide
    for i = 1, 8 do
        G.Import(guideString(ns, { title = "Guide " .. i, steps = { { t = "note", text = "n" }, { t = "note", text = "m" } } }))
        G.Next()
    end
    eq(G.Active().title, "Guide 8")
    eq(#G.History(), 5, "capped")
    eq(G.History()[1].title, "Guide 7", "newest first")
    eq(G.History()[5].title, "Guide 3")
    assert(G.Resume(2), "resume")
    eq(G.Active().title, "Guide 6"); eq(G.Active().i, 2, "back where it was")
    eq(#G.History(), 5); eq(G.History()[1].title, "Guide 8", "the replaced guide went to the history")
    -- importing the same guide again does not fill the history with copies
    local n = #G.History()
    G.Import(guideString(ns, { title = "Guide 6", steps = { { t = "note", text = "n" }, { t = "note", text = "m" } } }))
    assert(#G.History() <= 5)
    G.Clear(); eq(G.Active(), nil)
    eq(#G.History() <= 5, true); assert(n == 5)
end)

T.test_survives_reload = wrap(function()
    local ns = setup()
    ns.Guide.Import(sample(ns))
    ns.Guide.Next(); ns.Guide.Next()
    local db = _G.TorporSimDB
    local ns2 = setup({ keepdb = db })
    eq(ns2.Guide.Active().title, "Wolves"); eq(ns2.Guide.Active().i, 3)
    ns2.Guide.OnEvent("PLAYER_ENTERING_WORLD")
    eq(#calls.native, 1, "pin set again after /reload")
    -- damaged saved data does not error
    _G.TorporSimDB = { guide = { active = { title = 5, steps = "x", i = "y" }, history = "z" } }
    local ns3 = setup({ keepdb = _G.TorporSimDB })
    eq(ns3.Guide.Active(), nil); eq(#ns3.Guide.History(), 0)
    ns3.Guide.OnEvent("PLAYER_ENTERING_WORLD")
end)

T.test_bearing_text = wrap(function()
    local ns = setup()
    local G = ns.Guide
    _G.GetPlayerFacing = function() return 0 end -- facing north
    local env = { map = 1429, x = 50, y = 50 }
    eq(G.Bearing(env, { x = 50, y = 40 }), "ahead")
    eq(G.Bearing(env, { x = 60, y = 50 }), "right")
    eq(G.Bearing(env, { x = 50, y = 60 }), "behind")
    eq(G.Bearing(env, { x = 40, y = 50 }), "left")
    eq(G.Bearing(env, { x = 60, y = 40 }), "ahead-right")
    _G.GetPlayerFacing = function() return math.pi / 2 end -- facing west (counter-clockwise from north)
    eq(G.Bearing(env, { x = 40, y = 50 }), "ahead")
    _G.GetPlayerFacing = nil
    eq(G.Bearing(env, { x = 40, y = 50 }), nil, "no facing, no arrow")
end)

T.test_window_lists_steps_and_history = wrap(function()
    local ns = setup()
    local G = ns.Guide
    local function newFrame()
        local f = { text = "", shown = false, scripts = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "CreateFontString" or k == "CreateTexture" or k == "CreateAnimationGroup" then return function() return newFrame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame, _G.UIParent, _G.UISpecialFrames = function() return newFrame() end, newFrame(), {}
    G.Import(sample(ns))
    assert(G.win and G.win:IsShown(), "importing opens the step list")
    eq(#G.win.rows, 6); assert(G.win.rows[1].fs.text:find("Walk to Goldshire", 1, true))
    assert(G.win.info.text:find("Step 1/6", 1, true), G.win.info.text)
    G.win.rows[3].scripts.OnClick(G.win.rows[3])
    eq(G.Active().i, 3)
    G.Command("history"); eq(G.win.rows[1] and G.win.rows[1].shown, false, "nothing in the history yet")
    G.Clear()
    G.Command("history"); assert(G.win.rows[1].fs.text:find("Wolves", 1, true), "history row")
    G.win.rows[1].scripts.OnClick(G.win.rows[1])
    eq(G.Active().title, "Wolves"); eq(G.Active().i, 3, "resumed where it was")
    _G.CreateFrame, _G.UIParent, _G.UISpecialFrames = nil, nil, nil
end)

-- F144: a step in another zone shows the fastest way there (Travel.lua), once per step
T.test_other_zone_step_shows_fastest_way = wrap(function()
    local ns = setup()
    local G = ns.Guide
    local asked = 0
    ns.Travel = { Summary = function(ui, x, y, from) asked = asked + 1; assert(ui and x and y and from.ui); return "Fastest: fly > boat, about 6:55" end }
    ns.Way.MapByName = function(z) return ({ ["Elwynn Forest"] = 1429, Darkshore = 1439 })[z] end
    local env = { map = 1429, x = 10, y = 10 }
    eq(G.TravelLine({ zone = "Elwynn Forest", x = 20, y = 20 }, env), nil, "same zone: no travel line")
    local st = { zone = "Darkshore", x = 37, y = 44 }
    eq(G.TravelLine(st, env), "Fastest: fly > boat, about 6:55")
    G.TravelLine(st, env); eq(asked, 1, "planned once per step")
    G.TravelLine(st, { map = 1437, x = 50, y = 50 }); eq(asked, 2, "planned again from a new zone (the old answer is stale)")
    ns.Travel = nil
    eq(G.TravelLine({ zone = "Darkshore", x = 1, y = 1 }, env), nil, "no Travel module: nothing")
end)

T.test_attunement_way_still_works = wrap(function()
    local ns = setup()
    -- Way.lua keeps its attunement behaviour next to the runner
    assert(ns.Way.Guide and ns.Way.Set and ns.Way.STEPS[4182])
    local nat = ns.Way.Set({ { key = 4182, name = "x", text = "Kill dragonkin", map = 1428, x = 85.8, y = 68.9 } })
    eq(nat, true)
end)


-- F139: hints in guide steps
T.test_step_hint_decoded_capped_and_shown = wrap(function()
    local ns = setup()
    local long = string.rep("x", 300)
    local steps = { { t = "go", text = "Walk", zone = "Elwynn Forest", x = 42.1, y = 65.8, hint = "Ask for the |cffff0000 key" },
        { t = "note", text = "Done", hint = long }, { t = "note", text = "Plain" }, { t = "note", text = "Num", hint = 5 } }
    local g, err = ns.Guide.Decode(guideString(ns, { title = "H", steps = steps }))
    assert(g, err)
    eq(g.steps[1].hint, "Ask for the ||cffff0000 key", "pipes escaped")
    eq(#g.steps[2].hint, 120, "hint capped")
    eq(g.steps[3].hint, nil, "no hint stays nil")
    eq(g.steps[4].hint, nil, "non-string hint dropped")
    local u = ns.Guide.Decode(guideString(ns, { title = "U", steps = { { t = "note", text = "n", hint = string.rep("a", 119) .. "\195\169" } } }))
    eq(#u.steps[1].hint, 119, "no half UTF-8 character at the cut")
    ns.Guide.Start(g)
    assert(ns.Guide.InfoText():find("Ask for the ||cffff0000 key", 1, true), "info line carries the hint")
end)

---------------------------------------------------------------- F143 quest tour optimizer
local function stop(q, kind, x, y, extra)
    local s = { quest = q, kind = kind, map = 1429, x = x, y = y, text = kind .. " " .. q }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end

T.test_tour_pickup_before_turnin_and_nearest_first = wrap(function()
    local ns = setup()
    local G = ns.Guide
    -- the turn-in of quest 1 is nearest to the player, but its pickup is far: pickup must come first
    local out = G.Tour({ stop(1, "turnin", 11, 10), stop(1, "pickup", 60, 60), stop(2, "pickup", 12, 10) }, { map = 1429, x = 10, y = 10 })
    eq(#out.order, 3)
    assert(out.length <= ns.Guide.TourLength({ stop(2, "pickup", 12, 10), stop(1, "pickup", 60, 60), stop(1, "turnin", 11, 10) }, { map = 1429, x = 10, y = 10 }) + 1e-9, "no longer than the nearest-first walk")
    local pi, ti
    for i, s in ipairs(out.order) do if s.quest == 1 and s.kind == "pickup" then pi = i elseif s.quest == 1 then ti = i end end
    assert(pi < ti, "pickup before its turn-in")
end)

T.test_tour_chain_follows_prereq_turnin = wrap(function()
    local ns = setup()
    local out = ns.Guide.Tour({ stop(5, "pickup", 11, 10, { after = { 4 } }), stop(4, "pickup", 50, 50), stop(4, "turnin", 52, 50) }, { map = 1429, x = 10, y = 10 })
    local pos = {}
    for i, s in ipairs(out.order) do pos[s.kind .. s.quest] = i end
    assert(pos.turnin4 < pos.pickup5, "a chain quest is picked up after the earlier one is handed in")
end)

T.test_tour_shorter_than_listed_order_and_total_reported = wrap(function()
    local ns = setup()
    local list = { stop(1, "pickup", 80, 80), stop(2, "pickup", 12, 10), stop(3, "pickup", 78, 80), stop(4, "pickup", 14, 10) }
    local out = ns.Guide.Tour(list, { map = 1429, x = 10, y = 10 })
    local listed = ns.Guide.TourLength(list, { map = 1429, x = 10, y = 10 })
    assert(out.length < listed, "optimized shorter than listed order: " .. out.length .. " vs " .. listed)
    eq(ns.Guide.TourLength(out.order, { map = 1429, x = 10, y = 10 }), out.length)
end)

T.test_tour_other_zone_stops_last_and_bad_input_dropped = wrap(function()
    local ns = setup()
    local out = ns.Guide.Tour({ stop(1, "pickup", 90, 90), stop(2, "pickup", 5, 5, { map = 1411 }), { quest = 9, kind = "bogus", x = 1, y = 1 }, "junk", stop(3, "pickup", 0 / 0, 5) },
        { map = 1429, x = 10, y = 10 })
    eq(#out.order, 2, "bad stops are dropped")
    eq(out.order[1].quest, 1, "the zone you are in comes before another zone")
    eq(out.order[2].map, 1411)
end)

T.test_tour_caps_stops_and_empty = wrap(function()
    local ns = setup()
    local list = {}
    for i = 1, 200 do list[i] = stop(i, "pickup", i % 100, (i * 7) % 100) end
    eq(#ns.Guide.Tour(list, nil).order, ns.Guide.TOUR_MAX)
    eq(#ns.Guide.Tour({}, nil).order, 0)
    eq(#ns.Guide.Tour(nil, nil).order, 0)
end)

T.test_tour_from_guide_uses_remaining_accept_and_turnin_steps = wrap(function()
    local ns = setup()
    local G = ns.Guide
    G.Start({ title = "Wolves", steps = {
        { t = "accept", text = "Take A", zone = "Elwynn Forest", x = 80, y = 80, quest = 11 },
        { t = "kill", text = "Kill", zone = "Elwynn Forest", x = 50, y = 50, quest = 11 },
        { t = "accept", text = "Take B", zone = "Elwynn Forest", x = 12, y = 10, quest = 12 },
        { t = "turnin", text = "Hand in A", zone = "Elwynn Forest", x = 81, y = 80, quest = 11 },
        { t = "turnin", text = "Hand in B", zone = "Elwynn Forest", x = 13, y = 10, quest = 12 },
    } }, 3)
    local stops = G.TourStops()
    eq(#stops, 3, "steps from the current one on, only pickups and hand-ins with a place")
    local out = G.Tour(stops, { map = 1429, x = 10, y = 10 })
    eq(out.order[1].quest, 12)
    local ok, msg = G.TourStart(out)
    assert(ok, msg)
    eq(G.Active().title:sub(1, 4), "Tour", "the tour runs as a guide")
    eq(#G.Active().steps, 3)
    eq(G.Active().steps[1].t, "accept")
    eq(G.Active().steps[1].quest, 12)
end)

T.test_tour_start_empty_says_why = wrap(function()
    local ns = setup()
    local ok, msg = ns.Guide.TourStart({ order = {} })
    eq(ok, false); assert(msg and msg ~= "")
end)

return T
