-- Tools.lua (F300): John's typed tool registry. Schema validation, refusal of protected actions (they only become a prepared
-- button the player clicks), combat rule, per-tool allow-list, local log, the seed tools and the John inbox -> tools -> strip loop.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...)
    Mock.reset()
    _G.print = function() end
    return Mock.load("Json", "Settings", ...)
end
local function fresh()
    local ns = load("Tools")
    local TL = ns.Tools
    TL.reg, TL.prepared = {}, {} -- no seeds: only what the test registers
    return ns, TL
end

function T.test_register_refuses_bad_definitions()
    local _, TL = fresh()
    local run = function() return true end
    assert(TL.Register("market.price", { kind = "read", desc = "price", run = run }))
    eq(select(2, TL.Register("market.price", { kind = "read", desc = "again", run = run })), "duplicate", "same name twice")
    eq(select(2, TL.Register("Bad Name", { kind = "read", desc = "x", run = run })), "bad name")
    eq(select(2, TL.Register("x.y", { kind = "magic", desc = "x", run = run })), "bad kind")
    eq(select(2, TL.Register("x.z", { kind = "read", desc = "x" })), "no run")
    eq(select(2, TL.Register("x.w", { kind = "read", desc = "x", run = run, args = { n = { type = "float" } } })), "bad arg n")
    -- protected verbs (post, buy, cast, invite, delete, ...) are only ever prepared buttons
    for _, n in ipairs({ "market.buy", "market.post", "ah.cancel", "spell.cast", "group.invite", "mail.delete", "gear.equip" }) do
        eq(select(2, TL.Register(n, { kind = "action", desc = "x", run = run })), "protected: prepare only", n)
        eq(select(2, TL.Register(n .. "_x", { kind = "read", desc = "x", run = run })), "protected: prepare only", n .. " as read")
    end
    assert(TL.Register("market.buy", { kind = "prepare", desc = "buy", run = function() return { label = "Buy", click = run } end }))
end

function T.test_validate_types_bounds_and_unknown_keys()
    local _, TL = fresh()
    assert(TL.Register("t.v", { kind = "read", desc = "v", run = function(a) return a end, args = {
        item = { type = "id", req = true }, n = { type = "number", min = 1, max = 10 }, name = { type = "string", max = 5 },
        on = { type = "boolean" }, pane = { type = "enum", values = { "browse", "post" } } } }))
    local a = assert(TL.Validate("t.v", { item = 2589, n = 3, name = "ab", on = true, pane = "post" }))
    eq(a.item, 2589); eq(a.pane, "post")
    local function err(args) return select(2, TL.Validate("t.v", args)) end
    eq(err({}), "item: required")
    eq(err({ item = 0 }), "item: not an id")
    eq(err({ item = 1.5 }), "item: not an id")
    eq(err({ item = "2589" }), "item: not an id")
    eq(err({ item = 1, n = 11 }), "n: out of range")
    eq(err({ item = 1, n = "3" }), "n: not a number")
    eq(err({ item = 1, name = "toolong" }), "name: too long")
    eq(err({ item = 1, name = 5 }), "name: not a string")
    eq(err({ item = 1, on = "yes" }), "on: not a boolean")
    eq(err({ item = 1, pane = "delete" }), "pane: not one of browse, post")
    eq(err({ item = 1, extra = 1 }), "extra: unknown arg")
    eq(err("x"), "args: not a table")
    eq(select(2, TL.Validate("no.tool", {})), "unknown tool")
end

function T.test_call_runs_logs_and_refuses()
    local ns, TL = fresh()
    local ran = 0
    assert(TL.Register("t.read", { kind = "read", desc = "r", run = function() ran = ran + 1; return { n = ran } end }))
    assert(TL.Register("t.act", { kind = "action", desc = "a", run = function() ran = ran + 1; return true end }))
    assert(TL.Register("t.boom", { kind = "read", desc = "b", run = function() error("kaboom") end }))
    local r = TL.Call("t.read", {})
    assert(r.ok and r.r.n == 1, "read ran")
    eq(TL.Call("nope", {}).err, "unknown tool")
    assert(not TL.Call("t.boom", {}).ok, "errors are caught")
    -- combat: UI changes and actions wait; reads still answer
    _G.InCombatLockdown = function() return true end
    eq(TL.Call("t.act", {}).err, "in combat")
    assert(TL.Call("t.read", {}).ok, "read in combat")
    _G.InCombatLockdown = function() return false end
    -- allow-list: a tool turned off is refused
    TL.SetAllowed("t.act", false)
    eq(TL.Call("t.act", {}).err, "turned off in settings")
    TL.SetAllowed("t.act", true)
    assert(TL.Call("t.act", {}).ok)
    eq(ran, 3, "two reads and one action ran; refused calls did not")
    local log = TL.Log()
    eq(log[#log].name, "t.act"); eq(log[#log].ok, true)
    for _ = 1, 80 do TL.Call("t.read", {}) end
    assert(#TL.Log() <= TL.LOG_MAX, "log is bounded")
    assert(_G.TorporSimDB.tools.log == TL.Log(), "log is local (SavedVariables)")
    assert(ns.Tools == TL)
end

function T.test_prepared_actions_never_run_until_clicked()
    local _, TL = fresh()
    local bought = 0
    assert(TL.Register("market.buy", { kind = "prepare", desc = "buy", args = { item = { type = "id", req = true } },
        run = function(a) return { label = "Buy #" .. a.item, click = function() bought = bought + 1 end } end }))
    local r = TL.Call("market.buy", { item = 2589 })
    assert(r.ok, tostring(r.err)); eq(r.r.prepared, "Buy #2589")
    eq(bought, 0, "John's call does not buy")
    eq(#TL.Prepared(), 1)
    _G.InCombatLockdown = function() return true end
    eq(TL.Click(1), false, "no click in combat")
    _G.InCombatLockdown = function() return false end
    eq(TL.Click(1), true)
    eq(bought, 1, "the player's click buys")
    eq(#TL.Prepared(), 0, "one click, then gone")
    -- a prepare tool that returns no click is a failed call
    assert(TL.Register("t.prep", { kind = "prepare", desc = "p", run = function() return {} end }))
    assert(not TL.Call("t.prep", {}).ok)
    for i = 1, 5 do TL.Call("market.buy", { item = i }) end
    assert(#TL.Prepared() <= TL.PREPARED_MAX, "prepared buttons are bounded")
end

function T.test_results_for_the_strip_are_small()
    local _, TL = fresh()
    assert(TL.Register("t.big", { kind = "read", desc = "b", run = function() return { s = string.rep("x", 500) } end }))
    assert(TL.Register("t.ok", { kind = "read", desc = "o", run = function() return { v = 1 } end }))
    TL.RunAll({ { name = "t.big", args = {} }, { name = "t.ok", args = {} }, { name = "nope" }, "junk" })
    local tr = TL.Results()
    eq(#tr, 4)
    eq(tr[1].n, "t.big"); eq(tr[1].r, "too big")
    eq(tr[2].r.v, 1)
    eq(tr[3].e, "unknown tool"); eq(tr[4].e, "bad call")
    local many = {}
    for i = 1, 20 do many[i] = { name = "t.ok", args = {} } end
    TL.RunAll(many)
    eq(#TL.Results(), TL.CALLS_MAX, "calls per answer are bounded")
end

-- F123: sim.item_pct reads the site's per-item sim % (plan.up through Rolls.SimPct); a read tool, no digits, nothing protected
function T.test_sim_item_pct_tool()
    local ns = load("Tools")
    local TL = ns.Tools
    local def
    for _, t in ipairs(TL.List()) do if t.name == "sim.item_pct" then def = t end end
    assert(def and def.kind == "read" and def.desc ~= "" and def.returns, "registered as a read tool")
    assert(("sim.item_pct"):match("^[a-z]+%.[a-z_]+$") and not TL.ProtectedName("sim.item_pct"))
    ns.Rolls = { SimPct = function(id) if id == 102 then return 3.4, "dps" end if id == 101 then return -1.2, "hps" end end }
    local r = TL.Call("sim.item_pct", { id = 102 })
    assert(r.ok and r.r.pct == 3.4 and r.r.metric == "dps", tostring(r.err))
    r = TL.Call("sim.item_pct", { id = 101 })
    assert(r.ok and r.r.pct == -1.2 and r.r.metric == "hps", "negative passes through unchanged")
    r = TL.Call("sim.item_pct", { id = 5 })
    assert(r.ok and r.r == false, "not simulated: false")
    ns.Rolls = nil
    assert(TL.Call("sim.item_pct", { id = 102 }).err == "Rolls not loaded")
    assert(TL.Call("sim.item_pct", {}).err, "id is required")
end

function T.test_seed_tools_registered_and_none_protected()
    local ns = load("Tools")
    local TL = ns.Tools
    local names = {}
    for _, t in ipairs(TL.List()) do
        names[t.name] = t
        assert(t.desc and t.desc ~= "" and t.returns, t.name .. " documents itself")
        if TL.ProtectedName(t.name) then eq(t.kind, "prepare", t.name) end
    end
    for _, n in ipairs({ "tools.list", "ui.open", "guide.list", "guide.step", "guide.resume", "market.price", "quests.history", "craft.queue_add", "way.set",
        "calc.eval", "way.clear", "gear.plan", "gear.sets", "gear.load_set", "runs.list", "runs.best", "runs.week", "settings.get", "settings.toggle", "tip.item", "tip.settings", "farm.where", "farm.mob", "alttasks.summary", "alttasks.ignore_now", "bank.get_mats", "calls.list", "calls.bosses", "calls.dismiss", "guild.pitch", "guide.tour", "guide.tour_start" }) do
        assert(names[n], "seed " .. n)
    end
    eq(names["settings.toggle"].kind, "prepare", "toggle setting asks first")
    -- settings.toggle prepares a button; the setting flips only on the click
    local before = ns.Settings.Get("tips")
    local r = TL.Call("settings.toggle", { key = "tips" })
    assert(r.ok, tostring(r.err))
    eq(ns.Settings.Get("tips"), before, "not yet")
    TL.Click(1)
    eq(ns.Settings.Get("tips"), not before, "flipped by the click")
    eq(TL.Call("settings.toggle", { key = "nope" }).err, "unknown setting")
    eq(TL.Call("settings.get", { key = "tips" }).r.value, not before)
    TL.SetAllowed("way.set", false)
    local tl = TL.Call("tools.list", {}).r
    assert(tl.n >= 15 and tl.off[1] == "way.set", "tools.list counts the tools and names the ones turned off")
end

function T.test_raid_layout_tools_read_the_plan_and_prepare_one_click_move()
    local ns = load("Tools")
    local TL = ns.Tools
    local plan, applied = { { i = 1, name = "x", to = 2 }, { i = 2, name = "y", to = 3 } }, 0
    ns.Raid = { LayoutPlan = function() return plan end, ApplyLayout = function() applied = applied + 1; return #plan - 1 end }
    eq(TL.reg["raid.layout_plan"].kind, "read")
    eq(TL.reg["raid.layout_prepare"].kind, "prepare", "group moves are protected: a prepared button only")
    eq(TL.Call("raid.layout_plan", {}).r.moves, 2)
    local r = TL.Call("raid.layout_prepare", {})
    assert(r.ok, tostring(r.err))
    eq(applied, 0, "John moves nobody")
    TL.Click(1)
    eq(applied, 1, "one move per click")
    plan = {}
    eq(TL.Call("raid.layout_prepare", {}).err, "no moves to make")
end

function T.test_quests_history_tool_counts_and_recent_titles()
    local ns = load("Tools", "Journey")
    _G.UnitLevel = function() return 10 end
    local J = ns.Journey
    for i = 1, 5 do J.QuestAdd("accept", i) end
    J.QuestAdd("level", nil, nil, nil, 11)
    local r = ns.Tools.Call("quests.history", {})
    eq(r.r.n, 6); eq(r.r.by.accept, 5); eq(r.r.by.level, 1); eq(#r.r.recent, 3)
    eq(ns.Tools.reg["quests.history"].kind, "read")
end

function T.test_john_runs_inbox_tools_and_sends_results_next()
    Mock.reset()
    _G.print = function() end
    _G.time = function() return 1700000000 end
    _G.C_Timer = { After = function() end }
    _G.C_AddOns = { LoadAddOn = function(name)
        local n = tonumber(name:match("(%d+)$"))
        _G[string.format("TorporSimInbox%02d", n)] = { id = "q1", ts = 1700000000, text = "Here is the price.",
            tools = { { name = "t.echo", args = { item = 2589 } }, { name = "t.echo", args = { item = "bad" } } } }
        return true
    end, IsAddOnLoaded = function() return false end }
    local ns = Mock.load("Json", "Settings", "Tools", "Strip", "John")
    local TL = ns.Tools
    TL.reg = {}
    assert(TL.Register("t.echo", { kind = "read", desc = "e", args = { item = { type = "id", req = true } }, run = function(a) return { item = a.item } end }))
    eq(ns.John.PollOnce(), "answer")
    local tr = TL.Results()
    eq(#tr, 2); eq(tr[1].r.item, 2589); eq(tr[2].e, "item: not an id")
    local snap = ns.John.Snapshot("next question")
    assert(snap.tr == tr, "results ride on the next question")
    local payload = assert(ns.John.Pack("abcd", "q2", snap, 2000))
    assert(payload:find('"tr":', 1, true), payload)
    local bare = {}
    for k, v in pairs(snap) do if k ~= "tr" then bare[k] = v end end
    local without = assert(ns.John.Pack("abcd", "q2", bare, 2000))
    local small = assert(ns.John.Pack("abcd", "q2", snap, #without + 5))
    assert(not small:find('"tr":', 1, true), "tool results are dropped before the question")
    -- sent once: the question after next carries no stale results
    _G.TorporSimDB.john = nil
    ns.Strip = ns.Strip or {}
    ns.Strip.Send = function() end
    assert(ns.John.Send("thanks"), "sent")
    eq(TL.Results(), nil, "results go with one question only")
end

-- F250: the read tool lists quests that reward a missing BiS pick (read kind, no protected verb)
function T.test_quests_bis_rewards_tool_registered_and_reads()
    local ns = load("Tools")
    local t = ns.Tools.reg["quests.bis_rewards"]
    assert(t and t.kind == "read", "registered as a read tool")
    ns.Journal = { BisQuests = function() return { { q = "Gem of Light", inst = "Hall", text = "+6% Head" } } end }
    local r = t.run({})
    eq(#r, 1, "one row"); eq(r[1].text, "+6% Head"); eq(r[1].quest, "Gem of Light")
end

-- F118: guild.pitch gives John the public recruitment facts: guild name, size and class counts; never a member name
function T.test_guild_pitch_counts_only_no_names()
    local ns = load("Tools")
    _G.GetGuildInfo = function(u) if u == "player" then return "Aggro", "Member", 3, "Realm" end end
    _G.GetNumGuildMembers = function() return 3, 3, 3 end
    _G.GetGuildRosterInfo = function(i) local n = ({ "Maltahl", "Brannoc", "Morrabelle" })[i]; if n then return n .. "-Realm", "Member", 3, 60, "Shaman", "Stormwind", "", "", true, 0, "SHAMAN" end end
    local r = ns.Tools.Call("guild.pitch", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.guild, "Aggro", "guild name")
    eq(r.r.n, 3, "members")
    eq(r.r.classes.SHAMAN, 3, "class counts")
    eq(r.r.page, "#/join", "the site page")
    local j = ns.Json.encode(r.r)
    for _, nm in ipairs({ "Maltahl", "Brannoc", "Morrabelle" }) do assert(not j:find(nm, 1, true), nm .. " must not leak") end
    eq(ns.Tools.List()[1] and true, true)
end

function T.test_guide_tour_tools_read_and_start()
    Mock.reset()
    _G.print = function() end
    _G.C_Map, _G.C_QuestLog = nil, { IsQuestFlaggedCompleted = function() return false end, GetLogIndexForQuestID = function() return nil end } -- isolated from quest-log globals other tests leave
    local ns = Mock.load("Json", "Settings", "Way", "Pin", "Guide", "Tools")
    local TL = ns.Tools
    eq(TL.Call("guide.tour", {}).r.n, 0, "no guide: empty tour")
    ns.Guide.Start({ title = "G", steps = {
        { t = "accept", text = "Take A", x = 80, y = 80, map = 1429, quest = 1 },
        { t = "accept", text = "Take B", x = 12, y = 10, map = 1429, quest = 2 },
        { t = "turnin", text = "Hand in A", x = 81, y = 80, map = 1429, quest = 1 } } }, 1)
    local r = TL.Call("guide.tour", {}).r
    eq(r.n, 3); assert(r.length <= r.listed, "never longer than the listed order")
    assert(TL.Call("guide.tour_start", {}).ok)
    eq(ns.Guide.Active().title:sub(1, 5), "Tour:")
end

function T.test_tier1_tools_registered_and_safe()
    local ns = load("Tools")
    local TL = ns.Tools
    local names = {}
    for _, t in ipairs(TL.List()) do names[t.name] = t end
    eq(names["crafts.tier_one_plan"].kind, "read"); eq(names["crafts.tier_one_queue"].kind, "prepare", "queueing a craft is a prepare")
    eq(names["crafts.tier_one_open"].kind, "action")
    -- a fake Crafts + Queue: the plan result carries counts and ids, never an alt's name
    local queued
    ns.Queue = { Add = function(s, n) queued = { s, n }; return n end, WindowEnv = function() return {} end }
    ns.Crafts = { MyRanks = function() return {} end, Data = function() return {} end, Env = function() return {} end, Known = function() return {}, {} end,
        Tier1List = function() return { { i = 100, v = false } }, "pack" end,
        Tier1Plan = function(list)
            return { n = 1, known = true, me = 1, alt = 1, nobody = 0, norecipe = 0, total = 200, rows = { { id = 100, v = false, state = "me",
                best = { prof = "Blacksmithing", cost = 200, who = "", rec = { s = 5, n = "Helm" } } } } }
        end, OpenTier1 = function() ns.Crafts.opened = true end }
    local r = TL.Call("crafts.tier_one_plan", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.known, true); eq(r.r.rows[1].i, 100); eq(r.r.rows[1].u, true, "unconfirmed flag rides along")
    local j = ns.Json.encode(r.r)
    assert(not j:find("Bob", 1, true), "alt names never reach the server: " .. j)
    local q = TL.Call("crafts.tier_one_queue", { item = 100 })
    assert(q.ok and q.r.prepared, tostring(q.err)); eq(queued, nil, "nothing queued before the click")
    TL.Click(1)
    eq(queued[1], 5, "the click queues the recipe")
    eq(TL.Call("crafts.tier_one_queue", { item = 555 }).err, "not a Tier 1 craft you know")
    assert(TL.Call("crafts.tier_one_open", {}).ok); eq(ns.Crafts.opened, true)
end

function T.test_dock_tools_registered_as_reads()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Transfer", "FlightTimer", "Tools")
    for _, n in ipairs({ "dock.mailbox", "dock.flight" }) do
        local d = ns.Tools.reg[n]
        assert(d, n .. " registered"); eq(d.kind, "read", n)
        local r = ns.Tools.Call(n, {})
        assert(r.ok, n .. ": " .. tostring(r.err))
    end
end

function T.test_dock_flight_survives_throwing_cooldown()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Transfer", "FlightTimer", "Tools")
    _G.GetItemCooldown = function() error("boom") end
    ns.FlightTimer.Learn("A", "B", 10)
    local r = ns.Tools.Call("dock.flight", {})
    assert(r.ok, tostring(r.err)); eq(r.r.routes, 1)
    _G.GetItemCooldown = nil
end

function T.test_calc_eval_is_exact_and_safe()
    local ns = load("Tools")
    local TL = ns.Tools
    eq(TL.Call("calc.eval", { expr = "2+3*4" }).r.value, 14)
    eq(TL.Call("calc.eval", { expr = "(2+3)*4" }).r.value, 20)
    eq(TL.Call("calc.eval", { expr = "10/4" }).r.value, 2.5)
    eq(TL.Call("calc.eval", { expr = "-3+5" }).r.value, 2)
    eq(TL.Call("calc.eval", { expr = "1/0" }).r.value, nil, "div by zero")
    eq(TL.Call("calc.eval", { expr = "os.exit()" }).r.value, nil, "no identifiers")
    eq(TL.Call("calc.eval", { expr = "1+" }).r.value, nil, "incomplete")
    eq(TL.Call("calc.eval", { expr = "9999999999*9999999999*9999999999" }).r.value, nil, "too big")
    eq(TL.Call("calc.eval", { expr = "100000*100000" }).r.text, "10000000000", "big whole numbers print without %d overflow")
end

function T.test_calc_eval_review2_tiny_results()
    local TL = load("Tools").Tools
    eq(TL.Call("calc.eval", { expr = "1/3000" }).r.text, "0.000333333")
    eq(TL.Call("calc.eval", { expr = "0.001+0.002" }).r.text, "0.003")
    eq(TL.Call("calc.eval", { expr = "1/3" }).r.text, "0.33")
end

function T.test_calc_eval_review1_parity()
    local ns = load("Tools")
    local TL = ns.Tools
    eq(TL.Call("calc.eval", { expr = "1,5+2" }).r.value, nil, "comma only as thousands")
    eq(TL.Call("calc.eval", { expr = "1,2345+1" }).r.value, nil)
    eq(TL.Call("calc.eval", { expr = "1,200+1" }).r.value, 1201)
    eq(TL.Call("calc.eval", { expr = "1,200.5*2" }).r.value, 2401)
    eq(TL.Call("calc.eval", { expr = "1." }).r.value, nil, "trailing dot like the site")
    eq(TL.Call("calc.eval", { expr = "-0" }).r.text, "0", "no negative zero")
    eq(TL.Call("calc.eval", { expr = "0*-5" }).r.text, "0")
end

-- F139: John reads the smart macro ladder for the player's level (read only, no macro is written)
function T.test_macro_ladder_tool_is_read_only_and_exact()
    local ns = load("MacroData", "Macros", "Tools")
    local TL = ns.Tools
    local tool
    for _, t in ipairs(TL.List()) do if t.name == "macro.ladder" then tool = t end end
    assert(tool, "registered"); eq(tool.kind, "read")
    local r = TL.Call("macro.ladder", { kind = "bandage" })
    assert(r.ok, tostring(r.err))
    assert(r.r.body:find("^#showtooltip"), "macro text")
    assert(#r.r.body <= 255, "fits a macro")
    local said = false
    _G.print = function() said = true end
    _G.TorporSimCharDB = { macros = { extra = { bandage = "/script Foo()\n/say hi" } } }
    local r2 = TL.Call("macro.ladder", { kind = "bandage" })
    assert(not r2.r.body:find("/say", 1, true) and not r2.r.body:find("/script", 1, true), "ladder only, not the player's own lines")
    eq(said, false, "no chat output from a read tool")
    _G.TorporSimCharDB = nil
    eq(TL.Call("macro.ladder", { kind = "sword" }).ok, false, "unknown kind refused")
end

function T.test_crafts_stack_tool()
    local ns = load("Tools")
    local TL = ns.Tools
    ns.Crafts = { Data = function() return { profs = { Enchanting = { recipes = { { s = 7, n = "Enchant Weapon - Crusader", r = { 5, 4, 6, 2 } } } } } } end,
        StackFind = function(d, s) local r = d.profs.Enchanting.recipes[1]; if s == 7 then return r, "Enchanting" end end,
        Env = function() return { have = function() return 0 end } end, MyRanks = function() return {} end,
        Stack = function(rec, prof, n) return { crafts = n, buy = 99, missing = 2, partial = false, cost = 99, mats = { { id = 5, need = 4 * n, toget = 4 * n }, { id = 6, need = 2 * n, toget = 2 * n } } } end }
    local t = TL.reg["crafts.stack"]
    assert(t and t.kind == "read", "crafts.stack is a read tool")
    local r = t.run({ spell = 7, n = 5 })
    eq(r.crafts, 5); eq(r.mats[1].i, 5); eq(r.mats[1].n, 20); eq(r.buy, 99)
    eq(t.run({ spell = 8, n = 5 }), false, "unknown recipe")
end

function T.test_runs_best_tool_own_qualifying_clears_only()
    local ns = load("Tools", "RunCard")
    _G.UnitName = function() return "Me" end
    _G.GetRealmName = function() return "R" end
    local k = ns.RunCard.Key and ns.RunCard.Key() or "Me-R"
    _G.TorporSimDB = _G.TorporSimDB or {}
    _G.TorporSimDB.chars = { [k] = { runs = {
        { id = "a", inst = "dm", title = "The Deadmines", dur = 1300, bosses = 6, par = { bosses = 6 }, tier = "silver" },
        { id = "b", inst = "dm", title = "The Deadmines", dur = 1200, bosses = 6, par = { bosses = 6 }, partial = true },
        { id = "c", inst = "wc", title = "Wailing Caverns", dur = 900, bosses = 3 },
        { id = "d", inst = "sfk", title = "Shadowfang Keep", dur = 500, bosses = 2, par = { bosses = 5 } },
    } } }
    local r = ns.Tools.Call("runs.best", {})
    assert(r.ok, tostring(r.err))
    eq(#r.r, 2, "partial and unfinished runs do not qualify")
    eq(r.r[1].inst, "wc", "fastest first"); eq(r.r[2].dur, 1300, "the partial 1200 is ignored")
    eq(ns.Tools.Call("runs.best", { n = 1 }).r[1].inst, "wc")
end

function T.test_runs_week_tool_own_counts_only()
    local ns = load("Tools", "RunCard")
    _G.UnitName = function() return "Me" end
    _G.GetRealmName = function() return "R" end
    local k = ns.RunCard.Key and ns.RunCard.Key() or "Me-R"
    _G.TorporSimDB = _G.TorporSimDB or {}
    local mon = 1796601600 -- Monday 2026-12-07 00:00 UTC
    _G.TorporSimDB.chars = { [k] = { runs = {
        { id = "a", inst = "dm", when = mon + 3600, dur = 1200, bosses = 6, flawless = true, slots = { { name = "Other", class = "MAGE" } } },
        { id = "b", inst = "wc", when = mon + 7200, dur = 600, bosses = 3 },
        { id = "old", inst = "dm", when = mon - 86400, dur = 900, bosses = 6, flawless = true },
    } } }
    local r = ns.Tools.Call("runs.week", { now = mon + 5 * 86400 })
    assert(r.ok, tostring(r.err))
    eq(r.r.runs, 2, "only this week (Monday UTC)"); eq(r.r.flawless, 1); eq(r.r.minutes, 30)
    eq(r.r.name, nil, "no names in the answer")
end

return T
