-- F207 Ships.lua (spec naowh-transport-timers sections 4-9, interface-only rules of blackthornes-equipment): boat and zeppelin
-- departure timers from one cycle anchor on the server clock. Fake clock, position, taxi/swim, chat and comm.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, e, w) assert(a and math.abs(a - b) <= e, (w or "") .. ": " .. tostring(a) .. " ~ " .. tostring(b)) end

-- route 101: 300 s loop; dock 1 arrives at 20 and leaves at 50, dock 2 arrives at 150 and leaves at 180.
-- route 303: dock 3 arrives at 280 and leaves at 20 (wraps the loop end), dock 4 arrives at 140 and leaves at 160.
local DATA = {
    routes = {
        [101] = { name = "boat A - B", kind = "boat", side = "N", period = 300, stops = {
            { dock = 1, map = 1, x = 0, y = 0, arr = 20, dep = 50 }, { dock = 2, map = 1, x = 3000, y = 0, arr = 150, dep = 180 } } },
        [303] = { name = "zeppelin C - D", kind = "zeppelin", side = "N", period = 300, stops = {
            { dock = 3, map = 1, x = 500, y = 500, arr = 280, dep = 20 }, { dock = 4, map = 0, x = 9000, y = 9000, arr = 140, dep = 160 } } },
    },
    -- ship path pieces: world yards, cycle seconds at both ends. Route 101 sails +x at 20 yd/s from x=1000 (cycle 60) to x=1200 (cycle 70).
    segments = { { route = 101, map = 1, x1 = 1000, y1 = 500, x2 = 1200, y2 = 500, c1 = 60, c2 = 70 } },
    callers = { [77777] = { route = 101, dock = 2, map = 1234 } },
    zones = {},
}

local now, combat, sent, gsent, timers, consent, setClock
local function setup(o)
    o = o or {}
    Mock.reset()
    sent, gsent, timers, combat, now, consent = {}, {}, {}, false, 100000, o.consent ~= false
    _G.print = function() end
    _G.GetServerTime = function() return now end
    _G.time = function() return now end
    _G.GetTime = function() return now end
    _G.InCombatLockdown = function() return combat end
    _G.UnitGUID = function() return "Player-1234-0ABCDEF" end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitOnTaxi = function() return false end
    _G.IsSwimming = function() return false end
    _G.UnitInParty = function(n) return n == "Pat-Realm" or n == "Pat" end
    _G.UnitInRaid = function() return false end
    _G.C_DateAndTime = { GetSecondsUntilWeeklyReset = function() return 86400 end }
    _G.C_Timer = { After = function(d, f) timers[#timers + 1] = { d = d, f = f } end, NewTicker = function() return { Cancel = function() end } end }
    local ns = Mock.load("Json", "Settings", "Tools", "Ships")
    ns.Consent = { Get = function(k) return consent and k == "net" end }
    ns.Comm = { Send = function(kind, body) sent[#sent + 1] = { kind, body }; return "mid" end,
        SendGroup = function(kind, body) gsent[#gsent + 1] = { kind, body }; return "mid" end,
        InGuild = function(s) return s == "Gil-Realm" end }
    ns.Ships.SetData(DATA)
    return ns, ns.Ships
end

-- 4.1
function T.test_next_departure_from_anchor()
    local _, S = setup()
    S.SetTiming(101, { anchor = 99000, period = 300, src = "ride", at = 99000, n = 1 })
    -- 100000 - 99000 = 1000 = 3 loops + 100: phase 100. Dock 1 left at 50: next departure in 250. Dock 2 (arrives 150) leaves in 80.
    local r = S.Next(101, 1, now)
    eq(r.leaves, 250, "dock 1"); eq(r.docked, false)
    r = S.Next(101, 2, now)
    eq(r.leaves, 80, "dock 2"); eq(r.arrives, 50)
    now = 100055 -- phase 155: docked at dock 2 (150..180)
    r = S.Next(101, 2, now); eq(r.docked, true); eq(r.leaves, 25)
    -- wrap-around dock row (route 303: arrives 280, leaves 20)
    S.SetTiming(303, { anchor = 100000 - 290, period = 300, src = "ride", at = 100000, n = 1 }) -- phase 290 at 100000 (now 100055 -> 345 -> 45)
    now = 100000
    r = S.Next(303, 3, now); eq(r.docked, true, "290 is inside 280..20"); eq(r.leaves, 30)
    now = 100015 -- phase 305 % 300 = 5: still docked
    r = S.Next(303, 3, now); eq(r.docked, true); eq(r.leaves, 15)
    now = 100040 -- phase 30: left 10 s ago
    r = S.Next(303, 3, now); eq(r.docked, false); eq(r.leaves, 290)
    eq(S.Next(303, 99, now), nil, "an unknown dock")
    local u = S.Next(101, 1, now); assert(u, "known route")
    S.SetTiming(101, nil)
    local none, why = S.Next(101, 1, now)
    eq(none, nil); eq(why, "untimed")
end

-- 4.2
function T.test_click_arrival_sets_anchor()
    local _, S = setup()
    assert(S.Click(101, 2, "arrive", 100000))
    local t = S.Timing(101)
    eq(t.anchor, 100000 - 150); eq(t.src, "click"); eq(t.at, 100000)
    assert(S.Click(101, 2, "depart", 100500)) -- the newest click wins; a depart click uses the depart offset
    eq(S.Timing(101).anchor, 100500 - 180)
    -- a left-click arrival "now" reads as: docked, leaves in 30
    S.Click(101, 2, "arrive", 100600); now = 100600
    eq(S.Next(101, 2, now).leaves, 30)
    local ok = S.Click(101, 7, "arrive", 100600); eq(ok, nil, "unknown dock")
    ok = S.Click(999, 1, "arrive", 100600); eq(ok, nil, "unknown route")
end

-- 4.3
function T.test_second_click_refines_period_once_in_band()
    local _, S = setup()
    S.Click(101, 1, "arrive", 100000)
    S.Click(101, 1, "arrive", 100000 + 909) -- 3 cycles of 303 s: 1% off the data period
    near(S.Timing(101).period, 303, 0.01, "period measured")
    local _, S2 = setup()
    S2.Click(101, 1, "arrive", 100000)
    S2.Click(101, 1, "arrive", 100000 + 420) -- one cycle of 420 s: 40% off, k=1 is out of band and k=2 (210) too
    eq(S2.Timing(101).period, 300, "only re-anchored")
    eq(S2.Timing(101).anchor, 100420 - 20)
end

-- 4.7
function T.test_stale_click_estimate_after_six_cycles()
    local _, S = setup()
    S.Click(101, 1, "arrive", 100000)
    local r = S.Next(101, 1, 100000 + 5 * 300); assert(r and r.leaves, "within six cycles")
    local nr, why = S.Next(101, 1, 100000 + 7 * 300)
    eq(nr, nil); eq(why, "stale")
    assert(S.Text(101, 1, 100000 + 7 * 300):find("out of date"), "text says out of date")
    -- a ride has no age limit
    S.SetTiming(101, { anchor = 100000, period = 300, src = "ride", at = 100000, n = 1 })
    assert(S.Next(101, 1, 100000 + 900 * 300), "ride timings do not age out")
    -- a shipped anchor is out of date after about 300 cycles
    S.SetTiming(101, { anchor = 100000, period = 300, src = "shipped", at = 100000, n = 1 })
    assert(S.Next(101, 1, 100000 + 100 * 300), "shipped inside a day")
    eq(S.Next(101, 1, 100000 + 301 * 300), nil)
    -- a server clock that went backwards suspends the estimate
    S.SetTiming(101, { anchor = 100000, period = 300, src = "ride", at = 100000, n = 1 })
    local b, w = S.Next(101, 1, 100000 - 500); eq(b, nil); eq(w, "clock")
end

-- 4.4
local function pos(x, y) _G.UnitPosition = function() return y, x, 0, 1 end end -- UnitPosition gives y first, then x
function T.test_ride_counts_on_segment_at_speed()
    local _, S = setup()
    now = 200000; pos(1020, 505); S.Sample(now)
    now = 200000.8; pos(1036, 505) -- 16 yd in 0.8 s = 20 yd/s, +x, 5 yd off the path
    S.Sample(now)
    local t = S.Timing(101)
    assert(t, "a ride was timed"); eq(t.src, "ride")
    near(t.anchor, 200000.8 - 61.8, 1, "anchor")
    -- the next dock countdown follows from the ride
    local r = S.Next(101, 2, now)
    assert(r and r.leaves, "countdown after the ride")
end

function T.test_ride_ignored_when_on_taxi_or_swimming()
    local _, S = setup()
    _G.UnitOnTaxi = function() return true end
    now = 200000; pos(1020, 505); S.Sample(now); now = 200000.8; pos(1036, 505); S.Sample(now)
    eq(S.Timing(101), nil, "on a taxi")
    _G.UnitOnTaxi = function() return false end; _G.IsSwimming = function() return true end
    now = 200010; pos(1020, 505); S.Sample(now); now = 200010.8; pos(1036, 505); S.Sample(now)
    eq(S.Timing(101), nil, "swimming")
end

function T.test_ride_ignored_when_heading_opposite_or_too_slow()
    local _, S = setup()
    now = 200000; pos(1036, 505); S.Sample(now); now = 200000.8; pos(1020, 505); S.Sample(now) -- -x
    eq(S.Timing(101), nil, "opposite way")
    now = 200010; pos(1020, 505); S.Sample(now); now = 200010.8; pos(1024, 505); S.Sample(now) -- 5 yd/s
    eq(S.Timing(101), nil, "too slow")
    now = 200020; pos(1020, 540); S.Sample(now); now = 200020.8; pos(1036, 540); S.Sample(now) -- 40 yd off
    eq(S.Timing(101), nil, "too far from the path")
    now = 200030; pos(900, 505); S.Sample(now); now = 200030.8; pos(916, 505); S.Sample(now) -- before the segment's start
    eq(S.Timing(101), nil, "outside the ends")
end

function T.test_ride_lockout_30s()
    local _, S = setup()
    now = 200000; pos(1020, 505); S.Sample(now); now = 200000.8; pos(1036, 505); S.Sample(now)
    local n1 = S.Timing(101).n
    now = 200010; pos(1020, 505); S.Sample(now); now = 200010.8; pos(1036, 505); S.Sample(now) -- same ship ~10 s later (a second pass)
    eq(S.Timing(101).n, n1, "one timing per 30 s")
end

-- 4.5
function T.test_disagreeing_ride_starts_over()
    local _, S = setup()
    S.Ride(101, 100000, 100100)
    S.Ride(101, 100000 + 600 + 2, 100700) -- two loops later, 2 s off: agrees
    eq(S.Timing(101).n, 2); eq(S.Timing(101).anchor, 100000, "the anchor is kept")
    S.Ride(101, 100000 + 900 + 60, 101000) -- a minute off the loop: the ship was moved
    eq(S.Timing(101).n, 1); eq(S.Timing(101).anchor, 100960)
end

-- 4.8
function T.test_weekly_reset_drops_clicks_keeps_rides()
    local _, S = setup()
    _G.TorporSimDB.ships = nil
    S.Click(101, 1, "arrive", now - 3 * 86400) -- three days ago
    S.SetTiming(303, { anchor = 90000, period = 300, src = "ride", at = now - 3 * 86400, n = 2 })
    _G.C_DateAndTime.GetSecondsUntilWeeklyReset = function() return 6 * 86400 end -- the reset was a day ago
    S.WeeklyReset(now)
    eq(S.Timing(101), nil, "the click before the reset is gone")
    assert(S.Timing(303), "the ride stays")
    _G.C_DateAndTime.GetSecondsUntilWeeklyReset = nil
    S.Click(101, 1, "arrive", now - 3 * 86400); S.WeeklyReset(now)
    assert(S.Timing(101), "no reset clock: nothing dropped")
end

-- 4.10
local function body(route, anchor, periodMs, at, guid) return string.format("1;t;%d;%.0f;%.0f;%.0f;%s", route, anchor, periodMs, at, guid or "Player-1234-0PAT") end
function T.test_shared_timing_kept_not_forwarded()
    local ns, S = setup()
    S.OnGroup("Pat-Realm", body(101, 99000, 300000, 99500), nil, "Player-1234-0PAT")
    local t = S.Timing(101); assert(t, "stored"); eq(t.src, "shared")
    assert(S.Next(101, 1, now), "the countdown uses it")
    assert(S.Share(101) == nil and #sent == 0 and #gsent == 0, "never forwarded")
    -- the answer to an ask holds only our own timings
    S.SetTiming(303, { anchor = 99000, period = 300, src = "ride", at = 99900, n = 1 })
    S.Answer(now)
    local routes = {}
    for _, m in ipairs(sent) do routes[#routes + 1] = m[2] end
    local all = table.concat(routes, "|")
    assert(all:find(";303;", 1, true), "own ride answered")
    assert(not all:find(";101;", 1, true), "the shared one is not")
    -- an own ride clears the mark
    S.Ride(101, 99000, now)
    eq(S.Timing(101).src, "ride")
end

function T.test_shared_timing_from_future_rejected()
    local _, S = setup()
    S.OnGroup("Pat-Realm", body(101, 99000, 300000, now + 26), nil, "Player-1234-0PAT")
    eq(S.Timing(101), nil, "26 s in the future")
    S.OnGroup("Pat-Realm", body(101, 99000, 300000, now + 20), nil, "Player-1234-0PAT")
    assert(S.Timing(101), "inside the 25 s slack")
end

function T.test_shared_timing_wrong_period_rejected()
    local _, S = setup()
    S.OnGroup("Pat-Realm", body(101, 99000, 330000, 99500), nil, "Player-1234-0PAT")
    eq(S.Timing(101), nil, "10% off the route period")
    S.OnGroup("Pat-Realm", body(101, 99000, 304000, 99500), nil, "Player-1234-0PAT")
    assert(S.Timing(101), "1.3% off is fine")
    -- older than what we hold: ignored
    S.OnGroup("Pat-Realm", body(101, 88000, 300000, 99000), nil, "Player-1234-0PAT")
    eq(S.Timing(101).anchor, 99000, "an older timing never replaces a newer one")
end

function T.test_shared_timing_sender_checks()
    local _, S = setup()
    S.OnGroup("Pat-Realm", body(101, 99000, 300000, 99500, "Player-1234-0XXX"), nil, "Player-1234-0PAT")
    eq(S.Timing(101), nil, "body guid does not match the sender's")
    S.OnGroup("Eve-Realm", body(101, 99000, 300000, 99500), nil, "Player-1234-0PAT")
    eq(S.Timing(101), nil, "not in my group")
    S.OnGuild("Gil-Realm", body(101, 99000, 300000, 99500), nil, "Player-1234-0PAT")
    assert(S.Timing(101), "a guildmate")
    local _, S2 = setup()
    S2.OnGuild("Stranger-Realm", body(101, 99000, 300000, 99500), nil, "Player-1234-0PAT")
    eq(S2.Timing(101), nil, "not in my guild")
    S2.OnGuild("Gil-Realm", "1;t;101;nope", nil, "Player-1234-0PAT")
    S2.OnGuild("Gil-Realm", "1;t;999;99000;300000;99500;Player-1234-0PAT", nil, "Player-1234-0PAT")
    eq(S2.Timing(101), nil, "bad bodies and unknown routes are dropped")
    -- 12 per minute per sender
    local _, S3 = setup()
    for i = 1, 20 do S3.OnGuild("Gil-Realm", body(101, 99000, 300000, 99000 + i), nil, "Player-1234-0PAT") end
    assert(S3.Timing(101).at <= 99012, "the 13th and later were rate limited: " .. S3.Timing(101).at)
end

-- 4.10 ask / answer
function T.test_answer_spread_and_dedupe()
    local _, S = setup()
    S.SetTiming(101, { anchor = 99000, period = 300, src = "ride", at = 99900, n = 1 })
    S.SetTiming(303, { anchor = 99000, period = 300, src = "ride", at = 99900, n = 1 })
    S.OnGuild("Gil-Realm", "1;a", nil, "Player-1234-0GIL")
    eq(#timers, 1, "the answer waits")
    assert(timers[1].d >= 0 and timers[1].d <= 3, "0-3 s wait")
    eq(#sent, 0, "nothing sent at once")
    -- someone else answers route 101 with an equally fresh timing while we wait
    S.OnGuild("Gil-Realm", body(101, 99000, 300000, 99900, "Player-1234-0GIL"), nil, "Player-1234-0GIL")
    timers[1].f()
    eq(#sent, 1, "one ship left to answer")
    assert(sent[1][2]:find(";303;", 1, true), "route 303")
    -- guild answers at most every 30 s
    S.OnGuild("Gil-Realm", "1;a", nil, "Player-1234-0GIL")
    now = now + 10
    if timers[2] then timers[2].f() end
    eq(#sent, 1, "inside 30 s")
end

function T.test_no_send_in_combat_sent_after()
    local _, S = setup()
    S.Click(101, 1, "arrive", now) -- shares
    eq(#sent + #gsent, 1 + 0, "guild share went out")
    sent, gsent = {}, {}
    combat = true
    S.Ride(303, 99000, now)
    eq(#sent + #gsent, 0, "nothing in combat")
    combat = false
    S.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#sent, 1, "sent once combat ended")
    -- a queued share past its useful time is dropped
    sent = {}
    combat = true
    S.Ride(303, 99000 + 300, now)
    combat = false; now = now + 400
    S.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#sent, 0, "too old to send")
end

function T.test_share_needs_consent_and_setting()
    local _, S = setup({ consent = false })
    S.Click(101, 1, "arrive", now)
    eq(#sent + #gsent, 0, "no consent, no message")
    local ns, S2 = setup()
    ns.Settings.Set("shipShare", false)
    S2.Click(101, 1, "arrive", now)
    eq(#sent + #gsent, 0, "share off")
end

-- 4.9
function T.test_dockmaster_call_by_npc_id_not_text()
    local _, S = setup()
    S.watching = true
    local g = "Creature-0-1234-1-77-77777-00001A2B3C"
    S.OnCall("CHAT_MSG_MONSTER_YELL", "Le bateau arrive!", "Dockmaster", nil, nil, nil, nil, nil, nil, nil, nil, nil, g)
    local t = S.Timing(101); assert(t, "a localized line from the caller's GUID is an arrival"); eq(t.anchor, now - 150)
    -- the same caller again inside the stop: ignored
    local a = t.anchor
    now = now + 3
    S.OnCall("CHAT_MSG_MONSTER_YELL", "Another line", "Dockmaster", nil, nil, nil, nil, nil, nil, nil, nil, nil, g)
    eq(S.Timing(101).anchor, a, "ignored for the rest of the stop plus 5 s")
    -- another NPC with the same text
    local _, S2 = setup()
    S2.OnCall("CHAT_MSG_MONSTER_YELL", "Le bateau arrive!", "Dockmaster", nil, nil, nil, nil, nil, nil, nil, nil, nil, "Creature-0-1234-1-77-88888-00001A2B3C")
    eq(S2.Timing(101), nil, "other NPC")
    -- a secret GUID
    local _, S3 = setup()
    local secret = "Creature-0-1234-1-77-77777-00001A2B3C"
    _G.issecretvalue = function(v) return v == secret end
    S3.OnCall("CHAT_MSG_MONSTER_YELL", "x", "Dockmaster", nil, nil, nil, nil, nil, nil, nil, nil, nil, secret)
    eq(S3.Timing(101), nil, "secret GUID skipped")
    _G.issecretvalue = nil
    assert(S3.NpcId("Creature-0-1234-1-77-77777-00001A2B3C") == 77777)
    eq(S3.NpcId("Player-1234-0ABC"), nil)
end

-- 5
function T.test_off_registers_nothing()
    local ns, S = setup()
    ns.Settings.Set("shipTimers", false)
    local ticks, regs = 0, 0
    _G.C_Timer.NewTicker = function() ticks = ticks + 1; return { Cancel = function() end } end
    S.Refresh("ZONE_CHANGED_NEW_AREA")
    eq(ticks, 0, "no ticker"); eq(S.Watching(), false)
    eq(S.Next(101, 1, now), nil, "off: no countdown")
    eq(S.Text(101, 1, now), nil)
    eq(S.Click(101, 1, "arrive", now), nil, "off: clicks are ignored")
end

-- 4.1 / 4.11 display and Way
function T.test_text_and_soonest_wait()
    local _, S = setup()
    S.SetTiming(101, { anchor = 99000, period = 300, src = "ride", at = 99000, n = 1 }) -- phase 100 at now
    eq(S.Text(101, 2, now), "Leaves in 1:20")
    eq(S.Text(101, 1, now), "Leaves in 4:10")
    eq(S.Text(101, 1, nil), "Leaves in 4:10", "default clock")
    S.SetTiming(101, { anchor = 100000 - 160, period = 300, src = "ride", at = 99000, n = 1 }) -- phase 160: docked at dock 2, leaves in 20
    eq(S.Text(101, 2, now), "Leaves in 0:20")
    local _, st = S.Text(101, 2, now); eq(st, "warn", "under 30 s")
    eq(S.Text(303, 3, now), "not timed yet")
    -- the soonest boat at a dock: two routes serve nothing in common here, so the nearest dock's best
    S.SetTiming(303, { anchor = 100000 - 100, period = 300, src = "ride", at = 99000, n = 1 })
    local w = S.WaitNear(1, 505, 505, 100)
    eq(w.route, 303, "the dock at (500,500) is the nearest within 100 yd"); eq(w.dock, 3)
    eq(w.wait, 220, "phase 100, leaves at 20 of the next loop")
    eq(S.WaitNear(1, 5000, 5000, 100), nil, "no dock near")
end

function T.test_way_crossing_gets_wait()
    local _, S = setup()
    local W = { WithCrossing = nil }
    S.SetTiming(101, { anchor = 100000 - 100, period = 300, src = "ride", at = 99000, n = 1 })
    -- the label suffix: "wait ~1:20" fitted under 60 characters
    eq(S.WaitLabel("Travel: boat Auberdine -> Teldrassil", 80), "Travel: boat Auberdine -> Teldrassil, wait ~1:20")
    eq(#S.WaitLabel(string.rep("x", 58), 80) <= 60, true)
    eq(S.WaitLabel("Travel", nil), "Travel")
    local _ = W
end

-- John tools (F300)
function T.test_john_tools_registered_and_safe()
    local ns, S = setup()
    S.SetTiming(101, { anchor = 99000, period = 300, src = "ride", at = 99000, n = 1 })
    for _, n in ipairs({ "ships.next", "ships.timed", "ships.set_share", "ships.set_timers", "ships.forget_clicks" }) do assert(ns.Tools.reg[n], n .. " registered") end
    eq(ns.Tools.reg["ships.next"].kind, "read")
    eq(ns.Tools.reg["ships.set_share"].kind, "action")
    local r = ns.Tools.Call("ships.next", { query = "boat" })
    assert(r.ok and r.r and r.r.route == 101, "ships.next finds the soonest boat")
    r = ns.Tools.Call("ships.timed", {})
    assert(r.ok and r.r.n >= 1)
    r = ns.Tools.Call("ships.set_share", { on = false }); assert(r.ok)
    eq(ns.Settings.Get("shipShare"), false)
    r = ns.Tools.Call("ships.next", { query = 5 }); eq(r.ok, false, "bad arg type")
    combat = true
    r = ns.Tools.Call("ships.set_share", { on = true }); eq(r.ok, false, "actions never in combat")
    r = ns.Tools.Call("ships.next", {}); eq(r.ok, true, "reads do")
end

-- review: an ask flood schedules at most the per-sender rate; a stale click is never answered
function T.test_ask_flood_is_rate_limited_and_stale_clicks_not_answered()
    local _, S = setup()
    for _ = 1, 40 do S.OnGuild("Gil-Realm", "1;a", nil, "Player-1234-0GIL") end
    assert(#timers <= 12, "at most 12 answers scheduled, got " .. #timers)
    S.SetTiming(101, { anchor = now - 5000, period = 300, src = "click", at = now - 10 * 300, n = 1 }) -- ten cycles old
    S.SetTiming(303, { anchor = now - 5000, period = 300, src = "ride", at = now - 10 * 300, n = 1 })
    S.lastAnswer = {}
    S.Answer(now, "guild")
    local all = ""
    for _, m in ipairs(sent) do all = all .. m[2] end
    assert(not all:find(";101;", 1, true), "stale click not answered")
    assert(all:find(";303;", 1, true), "ride answered")
end

-- review: the wait is for a ship that goes where the leg goes (a tower served by two routes)
function T.test_wait_near_only_routes_that_reach_the_destination()
    local _, S = setup()
    local d = { routes = {
        [1] = { name = "boat X - Far", kind = "boat", side = "N", period = 300, stops = {
            { dock = 1, map = 1, x = 0, y = 0, arr = 20, dep = 50 }, { dock = 2, map = 1, x = 9000, y = 9000, arr = 150, dep = 180 } } },
        [2] = { name = "boat X - Elsewhere", kind = "boat", side = "N", period = 300, stops = {
            { dock = 1, map = 1, x = 0, y = 0, arr = 20, dep = 50 }, { dock = 3, map = 1, x = -9000, y = 9000, arr = 150, dep = 180 } } } },
        segments = {}, callers = {}, zones = {} }
    S.SetData(d)
    S.SetTiming(1, { anchor = now - 260, period = 300, src = "ride", at = now - 10, n = 1 }) -- leaves dock 1 in 90 s
    S.SetTiming(2, { anchor = now - 100, period = 300, src = "ride", at = now - 10, n = 1 }) -- leaves in 250 s... wait: sooner is route 1
    local w = S.WaitNear(1, 0, 0, 100)
    eq(w.route, 1, "no destination: the soonest")
    S.SetTiming(1, { anchor = now - 100, period = 300, src = "ride", at = now - 10, n = 1 }) -- now route 2 is the soonest
    S.SetTiming(2, { anchor = now - 260, period = 300, src = "ride", at = now - 10, n = 1 })
    eq(S.WaitNear(1, 0, 0, 100).route, 2, "soonest overall")
    w = S.WaitNear(1, 0, 0, 100, { map = 1, x = 9000, y = 9100 })
    eq(w.route, 1, "only route 1 reaches the destination")
    eq(S.WaitNear(1, 0, 0, 100, { map = 1, x = 5, y = 5 }), nil, "nothing goes there")
end

-- review: forgetting clicks works on a fresh DB; the rate table forgets expired senders
function T.test_forget_clicks_on_fresh_db()
    local _, S = setup()
    _G.TorporSimDB = {}
    eq(S.ForgetClicks(), 0, "nothing to forget, no error")
end

function T.test_rate_table_expires_old_senders()
    local ns, S = setup()
    ns.Comm.InGuild = function() return true end
    for i = 1, 50 do S.OnGuild("Peer" .. i .. "-Realm", "1;a", nil, "Player-1234-0P" .. i) end
    local before = #timers
    now = now + 120
    S.OnGuild("Late-Realm", "1;a", nil, "Player-1234-0LATE")
    assert(#timers > before, "a new sender is accepted after the old windows expired")
end

return T
