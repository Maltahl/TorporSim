-- F241 plan gear for another character: Level.PlanFor(key) points class, level, worn, bags, spec and stats at an alt's saved record;
-- Planner keeps its plan in the alt store (private); John tools take an index, never a name.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local DATA = { "200;head;20;leather;;sta=5;Quest: A", "201;head;25;leather;;agi=30,sta=8;The Deadmines - Smite",
    "400;head;10;cloth;;int=10,sp=5;Quest: Hat", "401;head;15;cloth;;int=20,sp=10;Quest: Better Hat", "402;head;19;cloth;;int=15;Quest: Bag Hat",
    "403;head;40;cloth;;int=90;Dungeon: Too High" }
local KEY = "Mira-Realm"
local function setup()
    Mock.reset({ globals = { UnitLevel = function() return 30 end } })
    _G.TorporSimCharDB, _G.TorporSimDB, _G.GetItemStats = nil, nil, nil
    _G.GetInventoryItemLink = function(_, s) local id = ({ [1] = 200 })[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:30|h[x]|h") end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "Panels", "Data")
    ns.ItemData = DATA
    ns.CharKey = function() return "Torpor-Realm" end
    for _, f in ipairs({ "Level", "BiS", "Chars", "ArmoryView", "Planner", "GearSets" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.Journal = { FavIds = function() return {} end, IsFav = function() return false end }
    _G.TorporSimDB = { chars = {
        ["Torpor-Realm"] = { name = "Torpor", class = "shaman", level = 30 },
        [KEY] = { name = "Mira", realm = "Realm", class = "mage", level = 20, spec = "Frost", gear = { [1] = 400 },
            bags = { { 402, 1 } }, bank = { { 401, 1 } }, plan = { stats = { 20, 20, 40, 90, 30 }, hit = 2 } } } }
    ns.Level.Invalidate()
    return ns
end

function T.test_planfor_points_class_level_and_gear_at_the_alt()
    local ns = setup()
    local LV = ns.Level
    eq(LV.PlayerClass(), "shaman"); eq(LV.PlayerLevel(), 30)
    eq(LV.PlanFor(KEY), true)
    eq(LV.PlanTarget(), KEY); eq(LV.PlayerClass(), "mage"); eq(LV.PlayerLevel(), 20); eq(LV.SpecName(), "Frost")
    eq(ns.Planner.Worn(1), 400, "the alt's worn helm, not yours (200)")
    eq(LV.PlanFor(nil), true); eq(LV.PlanTarget(), nil); eq(LV.PlayerClass(), "shaman"); eq(ns.Planner.Worn(1), 200)
    eq(LV.PlanFor("Nobody-Realm"), false, "unknown key refused"); eq(LV.PlanFor("Torpor-Realm"), false, "yourself is not an alt")
end

function T.test_gain_uses_the_alts_bags_bank_and_weights()
    local ns = setup()
    local LV = ns.Level
    LV.PlanFor(KEY)
    local ids = {}
    for _, c in ipairs(LV.Candidates(20, "mage")) do ids[c.id] = c end
    assert(ids[402] and ids[402].src == "In your bags" or ids[402].src, "alt bag item is a candidate")
    assert(ids[401], "alt bank item is a candidate")
    eq(ids[403], nil, "level 40 hat is not wearable at 20")
    local g = LV.GainOf(ids[401])
    assert(g and g > 0, "401 beats the worn 400 by the mage weights")
    local rows = LV.Rows(20)
    local head
    for _, r in ipairs(rows) do if r.slot == 1 then head = r end end
    eq(head.equippedId, 400); assert(head.best and head.best.id == 401, "best head is the bank hat")
    local wm = LV.Weights()
    LV.PlanFor(nil)
    local ws = LV.Weights()
    assert(wm ~= ws and wm.sp, "caster weights for the mage alt, shaman's own after")
end

function T.test_power_reads_the_alts_saved_stats()
    local ns = setup()
    local LV = ns.Level
    LV.PlanFor(KEY)
    local w = LV.Weights()
    local p = LV.Power()
    assert(p and p >= 90 * w.int, "power counts the alt's saved intellect (90), not your live stats: " .. tostring(p))
    local live = nil
    _G.UnitStat = function() live = true; return 1, 1 end
    LV.Invalidate(); LV.Power()
    eq(live, nil, "no live UnitStat read for an alt")
    local hit = LV.HitNow()
    eq(hit, 2, "alt hit from its record")
end

function T.test_own_tooltips_stay_off_while_planning_an_alt()
    local ns = setup()
    local LV = ns.Level
    assert(LV.TooltipLines(201) or true)
    LV.PlanFor(KEY)
    eq(LV.TooltipLines(401), nil); eq(LV.ValueLine(401), nil); eq(LV.UpgradeGain(401), nil)
end

function T.test_plan_lives_in_the_alt_store_not_your_char_db()
    local ns = setup()
    local P, LV = ns.Planner, ns.Level
    P.Put(401, 1)
    eq(P.Plan()[1], 401, "own plan")
    eq(_G.TorporSimCharDB.planner[1], 401)
    P.ForAlt(KEY)
    eq(P.Plan()[1], nil, "alt plan starts empty")
    eq(P.Put(402, 1), 1)
    eq(_G.TorporSimDB.chars[KEY].planner[1], 402, "stored in the alt record")
    eq(_G.TorporSimCharDB.planner[1], 401, "your own plan untouched")
    local st = P.Stats()
    eq(st[4][3], 90, "stats bar from the alt's saved stats")
    eq(st[4][4], 15 - 10, "planned 402 (int 15) replaces worn 400 (int 10)")
    P.ForAlt(nil)
    eq(P.Plan()[1], 401)
    eq(LV.PlanTarget(), nil)
end

function T.test_alts_list_and_cycle_skip_yourself()
    local ns = setup()
    local P = ns.Planner
    local l = P.AltList()
    eq(#l, 1); eq(l[1].key, KEY)
    eq(P.CycleAlt(), KEY); eq(ns.Level.PlanTarget(), KEY)
    eq(P.CycleAlt(), nil, "past the last alt: back to yourself"); eq(ns.Level.PlanTarget(), nil)
end

function T.test_planner_fields_are_private_and_out_of_charjson()
    local ns = setup()
    ns.Alts = dofile and nil
    assert(loadfile(Mock.addon_dir .. "/Alts.lua"))("TorporSim", ns)
    local found = false
    for _, k in ipairs(ns.Alts.PRIVATE) do if k == "planner" then found = true end end
    assert(found, "planner is an alt-store private field")
end

function T.test_snapshot_saves_plan_stats_when_readable()
    local ns = setup()
    local s = ns.Level.PlanSnapshot()
    eq(#s.stats, 5); eq(s.stats[1], 299)
    assert(s.hit ~= nil)
    ns.StatsSecret = function() return true end
    eq(ns.Level.PlanSnapshot(), nil, "secret stats: nothing saved")
end

function T.test_john_tools_take_an_index_and_return_no_alt_names()
    local ns = setup()
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Planner.lua"))("TorporSim", ns)
    ns.Planner.BindPane({ IsShown = function() return true end })
    local r = ns.Tools.Call("planner.for_alt", { n = 1 })
    assert(r.ok, tostring(r.err)); eq(r.r.ok, true); eq(r.r.alts, 1)
    eq(ns.Level.PlanTarget(), KEY)
    local u = ns.Tools.Call("planner.upgrades", {})
    assert(u.ok, tostring(u.err)); eq(u.r.alt, true)
    local blob = require and "" or ""
    for _, v in ipairs({ r.r, u.r }) do for _, x in pairs(v) do assert(not tostring(x):find("Mira"), "alt name in tool result") end end
    eq(ns.Tools.Call("planner.for_alt", { n = 0 }).r.ok, true); eq(ns.Level.PlanTarget(), nil)
    eq(ns.Tools.Call("planner.for_alt", { n = 5 }).r.ok, false)
    for _, t in ipairs(ns.Tools.List()) do
        if t.name == "planner.for_alt" then eq(t.kind, "action") end
    end
end

function T.test_setspecpick_while_an_alt_is_planned_does_not_error()
    local ns = setup()
    ns.Level.PlanFor(KEY)
    ns.Level.SetSpecPick(2)
    eq(ns.Level.SpecPick(), 2)
    ns.Level.PlanFor(nil)
    eq(ns.Level.SpecPick(), nil, "the alt's pick does not leak to you")
end

-- a minimal frame layer (no wow_frames install: it would leak into later test files)
local function built(ns)
    local frames, saved = {}, _G.CreateFrame
    _G.CreateFrame = function()
        local f = { ev = {} }
        function f:RegisterEvent(e) self.ev[e] = true end
        function f:SetScript(_, fn) self.fn = fn end
        frames[#frames + 1] = f
        return f
    end
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Planner.lua"))("TorporSim", ns)
    _G.CreateFrame = saved
    local shown = true
    local pane = { IsShown = function() return shown end, Show = function() shown = true end, Hide = function() shown = false end }
    ns.Planner.BindPane(pane)
    local function fire(e) local n = 0; for _, f in ipairs(frames) do if f.ev[e] and f.fn then f.fn(f, e); n = n + 1 end end; return n end
    return pane, { Fire = fire }
end

function T.test_for_alt_tool_is_a_noop_unless_the_gear_pane_is_shown()
    local ns = setup()
    local pane = built(ns)
    pane:Hide()
    local r = ns.Tools.Call("planner.for_alt", { n = 1 })
    eq(r.r.ok, false); assert(r.r.reason, "a reason is given"); eq(ns.Level.PlanTarget(), nil)
    pane:Show()
    eq(ns.Tools.Call("planner.for_alt", { n = 1 }).r.ok, true); eq(ns.Level.PlanTarget(), KEY)
end

function T.test_alt_pick_ends_on_logout_and_entering_world()
    for _, ev in ipairs({ "PLAYER_LOGOUT", "PLAYER_ENTERING_WORLD" }) do
        local ns = setup()
        local _, W = built(ns)
        ns.Level.PlanFor(KEY)
        assert(W.Fire(ev) > 0, "a frame listens for " .. ev)
        eq(ns.Level.PlanTarget(), nil, ev)
    end
end

function T.test_strip_private_removes_private_keys_from_a_copy()
    local ns = setup()
    if not ns.Alts then assert(loadfile(Mock.addon_dir .. "/Alts.lua"))("TorporSim", ns) end
    local rec = { name = "Mira", plan = { 1 }, loc = {}, planner = {}, level = 20 }
    local c = ns.Alts.StripPrivate(rec)
    eq(c.name, "Mira"); eq(c.level, 20)
    for _, k in ipairs(ns.Alts.PRIVATE) do eq(c[k], nil, k) end
    assert(rec.plan and rec.loc, "the original is untouched")
end

function T.test_non_planner_consumers_use_the_real_character_while_an_alt_is_picked()
    local ns = setup()
    for _, f in ipairs({ "PriceRule", "Rolls", "Sell" }) do pcall(function() assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end) end
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local LV, P = ns.Level, ns.Planner
    P.Put(201, 1)
    local own = ns.Rolls.FactsOf("item:201:0:0:0:0:0:0:0:30", { canNeed = true })
    eq(own.usable, true, "leather helm is usable by your shaman")
    local set = ns.GearSets.Save()
    eq(set.items[1], 201)
    LV.PlanFor(KEY)
    local f = ns.Rolls.FactsOf("item:201:0:0:0:0:0:0:0:30", { canNeed = true })
    eq(f.usable, true, "Rolls judge with the real character, not the alt mage")
    eq(LV.PlanTarget(), KEY, "the alt pick is restored after a real-player call")
    eq(#ns.Tools.Call("gear.plan", {}).r, 1, "gear.plan reads your plan")
    eq(ns.Tools.Call("gear.plan", {}).r[1].i, 201)
    local mine = ns.GearSets.All()[1]
    mine.items = { [1] = 200 }
    ns.GearSets.Update(mine)
    eq(mine.items[1], 200, "Update never saves the alt's plan into your set")
    ns.GearSets.Load(mine)
    eq(P.Plan()[1], nil, "Load never writes into the alt's plan")
    eq(LV.PlanTarget(), KEY)
    LV.PlanFor(nil)
    eq(P.Plan()[1], 201, "your own plan untouched")
    LV.PlanFor(KEY)
    eq(ns.Sell.AutoCtx().class, "shaman", "Sell sees your class")
    LV.PlanFor(nil)
end

return T
