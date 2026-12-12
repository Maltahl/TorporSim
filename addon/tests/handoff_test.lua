-- F049: smart waypoint handoff (Way.lua rules on the Pin.lua arbiter): vendor/repair stop at 90% full bags or low durability, class
-- trainer when new ranks are ready; the remembered merchant spot; John tools (F300 registry pattern).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local sets, combat
local function setup()
    Mock.reset()
    sets, combat = {}, false
    _G.print = function() end
    _G.InCombatLockdown = function() return combat end
    _G.IsInInstance = function() return false, "none" end
    _G.UnitIsGhost = function() return false end
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { uiMapID = m, position = { x = x, y = y } } end }
    local pin
    _G.C_Map = {
        SetUserWaypoint = function(p) pin = p; sets[#sets + 1] = { m = p.uiMapID, x = p.position.x } end,
        ClearUserWaypoint = function() pin = nil end,
        GetUserWaypoint = function() return pin end,
        HasUserWaypoint = function() return pin ~= nil end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
        GetMapInfo = function(id) local t = { [1429] = { name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }, [1415] = { name = "Eastern Kingdoms", mapType = 2 } }; return t[id] end,
    }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
    _G.WorldMapFrame = { IsShown = function() return false end, HookScript = function() end }
    _G.TorporSimCharDB = nil
    local ns = Mock.load("Json", "Settings", "Attune", "Way", "Pin", "Tools")
    ns.Tools.reg, ns.Tools.prepared = {}, {}
    return ns, ns.Way
end
local function teardown()
    for _, k in ipairs({ "UiMapPoint", "C_Map", "C_SuperTrack", "C_Timer", "InCombatLockdown", "IsInInstance", "UnitIsGhost", "WorldMapFrame" }) do _G[k] = nil end
end
local function wrap(f) return function() local ok, err = pcall(f); teardown(); assert(ok, err) end end

local V = { map = 1429, x = 40, y = 60, zone = "Elwynn Forest" }
local R = { map = 1429, x = 45, y = 65, zone = "Elwynn Forest" }
local TR = { map = 1429, x = 30, y = 20, npc = "Trainer Bob" }

T.test_bags_90_percent_pins_the_vendor = wrap(function()
    local _, W = setup()
    local d = W.Handoff({ free = 4, total = 40, vendor = V })
    eq(d.kind, "vendor"); eq(d.pt.map, 1429); eq(d.pt.x, 40)
    eq(W.Handoff({ free = 5, total = 40, vendor = V }), nil, "89 percent full: nothing yet")
    local why = select(2, W.Handoff({ free = 0, total = 40 }))
    eq(why, "no vendor known", "full bags but no merchant seen yet")
    eq(W.Handoff({ free = 0, total = 0, vendor = V }), nil, "no plain slots read: nothing")
end)

T.test_low_durability_wants_a_repair_vendor = wrap(function()
    local _, W = setup()
    local d = W.Handoff({ free = 30, total = 40, dur = 0.2, vendor = V, repair = R })
    eq(d.kind, "repair"); eq(d.pt.x, 45, "the repair spot, not the plain merchant")
    local r, why = W.Handoff({ free = 30, total = 40, dur = 0.2, vendor = V })
    eq(r, nil, "a merchant that cannot repair does not do"); eq(why, "no repair vendor known")
    eq(W.Handoff({ free = 30, total = 40, dur = 0.5, vendor = V, repair = R }), nil, "half worn is fine")
    eq(W.Handoff({ free = 2, total = 40, dur = 0.1, vendor = V, repair = R }).kind, "repair")
    eq(W.Handoff({ free = 2, total = 40, dur = 0.1, vendor = V }).kind, "vendor", "worn without a repair spot, bags full: the vendor still helps")
end)

T.test_trainer_on_new_ranks = wrap(function()
    local _, W = setup()
    local d = W.Handoff({ free = 30, total = 40, trainNow = 3, trainer = TR })
    eq(d.kind, "trainer"); eq(d.pt.x, 30); assert(d.pt.title:find("Trainer Bob"), d.pt.title)
    eq(W.Handoff({ free = 30, total = 40, trainNow = 0, trainer = TR }), nil, "nothing new to learn")
    eq(select(2, W.Handoff({ trainNow = 1 })), "no trainer known")
    eq(W.Handoff({ free = 30, total = 40, trainNow = 3, trainCost = 500, money = 100, trainer = TR }), nil, "not affordable yet")
    eq(W.Handoff({ free = 30, total = 40, trainNow = 3, trainCost = 500, money = 500, trainer = TR }).kind, "trainer")
    -- bags first: full bags block looting, the trainer waits
    eq(W.Handoff({ free = 1, total = 40, trainNow = 3, trainer = TR, vendor = V }).kind, "vendor")
end)

T.test_run_requests_and_releases_the_pin = wrap(function()
    local ns, W = setup()
    local P = ns.Pin
    assert(P.ORDER[#P.ORDER - 1] == "smart" and P.ORDER[#P.ORDER] == "attune", "smart sits above the attunement queue")
    eq(W.HandoffRun({ free = 2, total = 40, vendor = V }), "vendor")
    eq(P.Owner(), "smart"); eq(#sets, 1)
    eq(W.HandoffRun({ free = 2, total = 40, vendor = V }), "vendor"); eq(#sets, 1, "same stop: not re-placed")
    eq(W.HandoffRun({ free = 30, total = 40, vendor = V }), nil)
    eq(P.Owner(), nil, "bags emptied: the stop is released")
    -- a guide step outranks it; the stop is kept for later
    P.Request("guide", { map = 1429, x = 70, y = 70, key = "g1" })
    W.HandoffRun({ free = 2, total = 40, vendor = V })
    eq(P.Owner(), "guide"); assert(P.req.smart, "stored behind the guide")
    P.Release("guide"); eq(P.Owner(), "smart")
end)

T.test_combat_defers_via_the_arbiter = wrap(function()
    local ns, W = setup()
    combat = true
    W.HandoffRun({ free = 1, total = 40, vendor = V })
    eq(#sets, 0, "no pin write in combat")
    combat = false
    ns.Pin.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#sets, 1, "placed after the fight")
end)

T.test_setting_off_stops_the_auto_stop = wrap(function()
    local ns, W = setup()
    ns.Settings.Set("waySmart", false)
    eq(W.HandoffRun({ free = 1, total = 40, vendor = V }), nil)
    eq(ns.Pin.Owner(), nil)
end)

T.test_remember_the_merchant = wrap(function()
    local _, W = setup()
    W.HandoffMerchant(true)
    local h = _G.TorporSimCharDB.handoff
    eq(h.vendor.map, 1429); eq(h.vendor.x, 50); eq(h.repair.x, 50)
    _G.C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.2, 0.3 end } end
    W.HandoffMerchant(false)
    eq(h.vendor.x, 20, "the latest merchant is the vendor"); eq(h.repair.x, 50, "a non-repair merchant keeps the repair spot")
    eq(W.HandoffFacts().repair.x, 50)
end)

T.test_arrival_is_not_pinned_again = wrap(function()
    local ns, W = setup()
    local P = ns.Pin
    eq(W.HandoffRun({ free = 1, total = 40, vendor = V }), "vendor")
    assert(P.arrive.smart, "arrival handler registered")
    P.arrive.smart()
    eq(P.Owner(), nil, "released at arrival")
    local n = #sets
    eq(W.HandoffRun({ free = 1, total = 40, vendor = V }), nil, "still full: not asked again")
    eq(#sets, n); eq(P.Owner(), nil)
    W.HandoffRun({ free = 30, total = 40, vendor = V }) -- the condition clears once
    eq(W.HandoffRun({ free = 1, total = 40, vendor = V }), "vendor", "and comes back when it returns")
end)

T.test_merchant_shift_does_not_repin_at_your_feet = wrap(function()
    local ns, W = setup()
    local P = ns.Pin
    W.HandoffMerchant(false) -- stood at 50,50
    local facts = { free = 1, total = 40, vendor = _G.TorporSimCharDB.handoff.vendor }
    eq(W.HandoffRun(facts), "vendor")
    P.arrive.smart()
    _G.C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.51, 0.49 end } end
    W.HandoffMerchant(false) -- the window opens a step away
    eq(_G.TorporSimCharDB.handoff.vendor.x, 50, "a spot within 2 percent is not moved")
    local n = #sets
    eq(W.HandoffRun({ free = 1, total = 40, vendor = _G.TorporSimCharDB.handoff.vendor }), nil, "still full: not asked again")
    eq(#sets, n)
    _G.C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.8, 0.8 end } end
    W.HandoffMerchant(false)
    eq(_G.TorporSimCharDB.handoff.vendor.x, 80, "a different merchant moves it")
end)

T.test_pin_tool_respects_arrival = wrap(function()
    local ns, W = setup()
    W.RegisterTools()
    W.HandoffFacts = function() return { free = 1, total = 40, vendor = V } end
    local TL = ns.Tools
    eq(TL.Call("way.handoff_pin").ok, true)
    assert(ns.Pin.arrive.smart, "the tool registers the arrival handler")
    ns.Pin.arrive.smart()
    eq(TL.Call("way.handoff_pin").ok, false, "you are already there")
    eq(ns.Pin.Owner(), nil)
end)

T.test_trainer_map_and_cheapest_spell = wrap(function()
    local ns, W = setup()
    ns.Butler = { Trainer = function() return { map = 1429, zone = "Somewhere Else", x = 10, y = 20, npc = "Bob" } end }
    _G.GetMoney = function() return 150 end
    _G.UnitLevel = function() return 10 end
    ns.Log = { TrainNext = function() return { nowN = 2, nowCost = 900, rows = { { level = 8, cost = 800 }, { level = 10, cost = 100 }, { level = 12, cost = 5 } } } end }
    local f = W.HandoffFacts()
    eq(f.trainer.map, 1429, "the remembered map is used when present")
    eq(f.trainCost, 100, "the cheapest ready spell, not the sum and not later levels")
    eq(W.Handoff({ free = 30, total = 40, trainNow = f.trainNow, trainCost = f.trainCost, money = f.money, trainer = f.trainer }).kind, "trainer")
    _G.GetMoney, _G.UnitLevel = nil, nil
end)

T.test_events_queue_one_run = wrap(function()
    local ns, W = setup()
    local timers = {}
    _G.C_Timer.After = function(_, fn) timers[#timers + 1] = fn end
    _G.CanMerchantRepair = function() return true end
    W.HandoffFacts = function() return { free = 1, total = 40, vendor = _G.TorporSimCharDB.handoff.vendor } end
    eq(W.HandoffEvent("MERCHANT_SHOW"), true)
    eq(W.HandoffEvent("PLAYER_MONEY"), true, "gold changes re-check the trainer")
    eq(#timers, 1, "coalesced")
    eq(_G.TorporSimCharDB.handoff.repair.x, 50)
    timers[1]()
    eq(ns.Pin.Owner(), "smart")
    eq(W.HandoffEvent("PLAYER_ENTERING_WORLD"), false, "the route restore still runs")
    eq(#timers, 2, "but one smart check is queued")
    _G.CanMerchantRepair = nil
end)

T.test_john_tools_registry = wrap(function()
    local ns, W = setup()
    W.RegisterTools()
    local TL = ns.Tools
    for _, n in ipairs({ "way.handoff_status", "way.handoff_pin" }) do assert(TL.reg[n], n .. " registered") end
    eq(TL.reg["way.handoff_status"].kind, "read"); eq(TL.reg["way.handoff_pin"].kind, "action")
    assert(not TL.ProtectedName("way.handoff_status") and not TL.ProtectedName("way.handoff_pin"), "no protected verb in the names")
    W.HandoffFacts = function() return { free = 1, total = 40, vendor = V } end
    local r = TL.Call("way.handoff_status")
    eq(r.ok, true); eq(r.r.kind, "vendor")
    assert(not tostring(r.r.text):find("Bob"), "no names in a result")
    eq(TL.Call("way.handoff_pin").ok, true); eq(ns.Pin.Owner(), "smart")
    W.HandoffFacts = function() return { free = 30, total = 40 } end
    eq(TL.Call("way.handoff_pin").ok, false, "nothing to hand off")
    combat = true
    eq(TL.Call("way.handoff_pin").err, "in combat", "actions never run in combat")
end)

return T
