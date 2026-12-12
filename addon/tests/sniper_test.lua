-- Sniper.lua (F377, spec tsm-ah-shopping.md S6): repeating SearchForItemKeys rounds over the sniper groups' items + the watch list,
-- a pause between rounds (30 s, 10-120), new listings under max on top with a sound, buy one click per purchase via Shop.Buyer,
-- stops on AH close and combat; John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...)
    Mock.reset()
    _G.print = function() end
    return Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", "AuctionTools", "Shop", "Browse", "Sniper", ...)
end

-- a fake AH: browse = {id = minPrice}, list = {id = {{auction, unit, qty}}}; records what was sent
local function fakeApi()
    local a = { sent = {}, sounds = 0, timers = {}, browse = {}, list = {}, ready = true }
    function a.keys(ids) a.sent[#a.sent + 1] = "keys:" .. table.concat(ids, ",") end
    function a.results() local out = {}; for id, m in pairs(a.browse) do out[#out + 1] = { id = id, min = m } end return out end
    function a.item(id) a.sent[#a.sent + 1] = "item:" .. id end
    function a.listings(id) return a.list[id] or {} end
    function a.sound() a.sounds = a.sounds + 1 end
    a.dogs = {}
    function a.after(s, fn) if s == _G.TorporSim.Sniper.WAIT then a.dogs[#a.dogs + 1] = fn else a.timers[#a.timers + 1] = { s = s, fn = fn } end end
    function a.throttleReady() return a.ready end
    return a
end
-- answer every query the engine sends until it waits for the next round
local function drive(E, a)
    for _ = 1, 50 do
        local s = E.state
        if s == "keys" then E.Event("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        elseif s == "item" then E.Event("ITEM_SEARCH_RESULTS_UPDATED")
        else return end
    end
end
local function nextRound(a) local t = table.remove(a.timers, 1); assert(t, "a next round is scheduled"); t.fn() end

function T.test_sniper_scope_required()
    local N = load().Sniper
    local E = N.Engine(fakeApi())
    eq(E.Start({}), false)
    eq(E.msg, "Add a sniper group or watch items first")
    eq(E.running, false)
end

function T.test_sniper_under_max_only()
    local N = load().Sniper
    local a = fakeApi()
    local E = N.Engine(a)
    a.browse = { [10] = 50, [20] = 500 } -- 20's cheapest is over its max: its listings are never read
    a.list[10] = { { auction = 1, unit = 50, qty = 1 }, { auction = 2, unit = 90, qty = 1 }, { auction = 3, unit = 101, qty = 2 } }
    assert(E.Start({ { id = 10, max = 100 }, { id = 20, max = 100 } }))
    eq(a.sent[1], "keys:10,20", "one SearchForItemKeys over the scope")
    drive(E, a)
    eq(table.concat(a.sent, " "), "keys:10,20 item:10", "only items whose cheapest is under max get a listing query")
    eq(#E.hits, 2, "listings over max are no hit")
    eq(E.hits[1].unit + E.hits[2].unit, 140)
    eq(a.sounds, 1, "a round with new hits sounds once")
    eq(a.timers[1].s, 30, "30 s pause by default")
    eq(E.state, "wait")
end

function T.test_sniper_new_only()
    local N = load().Sniper
    local a = fakeApi()
    local E = N.Engine(a)
    a.browse = { [10] = 50 }
    a.list[10] = { { auction = 1, unit = 50, qty = 1 } }
    E.Start({ { id = 10, max = 100 } })
    drive(E, a)
    eq(#E.hits, 1); eq(a.sounds, 1)
    -- round 2: the same listing again, plus a new one: the new one goes on top, one more sound
    a.list[10] = { { auction = 1, unit = 50, qty = 1 }, { auction = 7, unit = 60, qty = 1 } }
    nextRound(a); drive(E, a)
    eq(E.round, 2)
    eq(#E.hits, 2); eq(E.hits[1].auction, 7, "the new listing is on top"); eq(a.sounds, 2)
    -- round 3: nothing new, and listing 1 is gone (sold): its hit goes, no sound
    a.list[10] = { { auction = 7, unit = 60, qty = 1 } }
    nextRound(a); drive(E, a)
    eq(#E.hits, 1); eq(E.hits[1].auction, 7); eq(a.sounds, 2, "no new listing, no sound")
    -- a dismissed hit stays away while it is still listed
    E.Dismiss(1)
    nextRound(a); drive(E, a)
    eq(#E.hits, 0, "dismissed stays dismissed")
    -- round: the item's cheapest is now over max: its hits go without a listing query
    a.list[10] = { { auction = 8, unit = 70, qty = 1 } }
    nextRound(a); drive(E, a)
    eq(#E.hits, 1)
    a.browse = { [10] = 500 }
    local n = #a.sent
    nextRound(a); drive(E, a)
    eq(#E.hits, 0, "priced out"); eq(#a.sent, n + 1, "only the keys query")
end

function T.test_sniper_stops_on_close_and_combat()
    local N = load().Sniper
    for _, e in ipairs({ "AUCTION_HOUSE_CLOSED", "PLAYER_REGEN_DISABLED" }) do
        local a = fakeApi()
        local E = N.Engine(a)
        a.browse = { [10] = 50 }
        E.Start({ { id = 10, max = 100 } })
        E.Event(e)
        eq(E.running, false, e)
        local n = #a.sent
        E.Event("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") -- a late answer does nothing
        for _, t in ipairs(a.timers) do t.fn() end
        eq(#a.sent, n, e .. ": nothing sent after the stop")
    end
    local a = fakeApi()
    local E = N.Engine(a)
    E.Start({ { id = 10, max = 100 } })
    E.Stop()
    eq(E.running, false, "Stop button")
    eq(E.Start({ { id = 10, max = 100 } }, true), false, "never starts in combat")
end

function T.test_pause_setting_and_chunks()
    local N = load().Sniper
    eq(N.SetPause(5), 10); eq(N.SetPause(500), 120); eq(N.SetPause(45), 45); eq(N.Pause(), 45)
    local a = fakeApi()
    local E = N.Engine(a)
    local scope = {}
    for i = 1, 45 do scope[i] = { id = i, max = 100 } end
    E.Start(scope)
    drive(E, a)
    eq(#a.sent, 3, "45 keys go as 20 + 20 + 5 (probe P7 unknown)")
    eq(a.timers[1].s, 45, "the pause setting")
    -- the throttle: nothing is sent until the AH is ready
    a.ready, a.sent = false, {}
    nextRound(a)
    eq(#a.sent, 0, "waits for the throttle")
    a.ready = true
    E.Event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eq(#a.sent, 1)
end

function T.test_scope_from_groups_and_watch()
    local ns = load()
    local N, G, A = ns.Sniper, ns.Groups, ns.AuctionTools
    eq(#N.Scope(), 0)
    G.Create("Herbs"); G.Add("Herbs", 2447); G.Add("Herbs", 765)
    G.SaveOp("snipe", "Cheap", { max = "1g" })
    G.SetOp("Herbs", "snipe", "Cheap")
    G.Create("Ore"); G.Add("Ore", 2770) -- no snipe operation: not in scope
    A.WatchSet(A.Watch(), 2770, 5000)
    A.WatchSet(A.Watch(), 765, 20000) -- in both: the higher max
    local s, by = N.Scope(), {}
    for _, x in ipairs(s) do by[x.id] = x.max end
    eq(#s, 3); eq(by[2447], 10000); eq(by[765], 20000); eq(by[2770], 5000)
end

function T.test_buy_goes_through_shop_buyer()
    local N = load().Sniper
    local a = fakeApi()
    local E = N.Engine(a)
    a.browse = { [10] = 50 }
    a.list[10] = { { auction = 1, unit = 50, qty = 3 } }
    E.Start({ { id = 10, max = 100 } })
    drive(E, a)
    local clicked
    local B = { state = "idle", Click = function(row, combat) clicked = { row = row, combat = combat }; return true end }
    E.buyer = B
    assert(E.Buy(1, false))
    eq(clicked.row.line.id, 10); eq(clicked.row.toBuy, 3); eq(clicked.row.maxEach, 100, "never above the sniper max"); eq(clicked.row.maxTotal, 150)
    eq(E.Buy(1, true), false, "not in combat")
    eq(E.Buy(9, false), false, "no such hit")
    E.Bought(10, 3)
    eq(#E.hits, 0, "a bought hit goes")
end

-- a lost answer (throttled, dropped) must not stall the repeating rounds for good
function T.test_lost_answer_does_not_stall()
    local N = load().Sniper
    local a = fakeApi()
    local E = N.Engine(a)
    a.browse = { [10] = 50 }
    a.list[10] = { { auction = 1, unit = 50, qty = 1 } }
    E.Start({ { id = 10, max = 100 } })
    eq(E.state, "keys")
    for _, fn in ipairs(a.dogs) do fn() end -- no BROWSE_RESULTS_UPDATED ever came
    eq(E.state, "wait", "the round ends after the wait and the next is scheduled")
    nextRound(a); drive(E, a)
    eq(#E.hits, 1, "the next round works")
    -- a stale watchdog from an answered step does nothing
    local n = #a.sent
    for _, fn in ipairs(a.dogs) do fn() end
    eq(#a.sent, n); eq(E.state, "wait")
end

-- the Buy button acts on the hit it was made for, never on another hit's pending purchase
function T.test_buy_targets_its_own_hit()
    local N = load().Sniper
    local a = fakeApi()
    local E = N.Engine(a)
    a.browse = { [10] = 50, [20] = 50 }
    a.list[10] = { { auction = 1, unit = 50, qty = 1 } }
    a.list[20] = { { auction = 2, unit = 50, qty = 1 } }
    E.Start({ { id = 10, max = 100 }, { id = 20, max = 100 } })
    drive(E, a)
    local clicks = {}
    local B = { state = "idle" }
    function B.Click(row) clicks[#clicks + 1] = row.line.id; B.state = "confirm"; return true end
    E.buyer = B
    assert(E.Buy(1, false))
    local first = E.hits[1].id
    eq(E.Buy(2, false), false, "another hit's Buy does not confirm the pending purchase")
    eq(#clicks, 1)
    -- a prepared John button keeps its listing when a new round puts new hits on top
    B.state = "idle"; clicks = {}
    local second = E.hits[2]
    table.insert(E.hits, 1, { id = 30, auction = 3, unit = 10, qty = 1, max = 100 })
    assert(E.BuyAuction(second.auction, false))
    eq(clicks[1], second.id, "bought the prepared hit, not the new top one")
    assert(first ~= second.id)
end

function T.test_john_tools()
    local ns = load()
    local TL = ns.Tools
    for _, n in ipairs({ "sniper.status", "sniper.hits", "sniper.start", "sniper.stop", "sniper.set_pause", "sniper.dismiss", "sniper.prepare_buy" }) do
        assert(TL.reg[n], "registered: " .. n)
    end
    eq(TL.reg["sniper.prepare_buy"].kind, "prepare", "buying is a button the player clicks")
    eq(TL.reg["sniper.start"].kind, "action")
    eq(TL.reg["sniper.set_pause"].run({ seconds = 60 }).pause, 60)
    local st = TL.reg["sniper.status"].run({})
    eq(st.running, false); eq(st.pause, 60)
end

return T
