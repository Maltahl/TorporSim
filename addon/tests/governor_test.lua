-- Governor.lua: encounter detector, silence governor (comm / scan / toast channels) and the per-module circuit breaker.
-- Fake clock + fake C_Timer; the events go straight to G.OnEvent. Spec: wow-forever-cleanroom/specs/encounter-silence-governor.md §6.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local clock, timers
local function advance(dt)
    local target = clock + dt
    while true do
        local best
        for i, t in ipairs(timers) do if not t.dead and t.at <= target + 1e-9 and (not best or t.at < timers[best].at) then best = i end end
        if not best then break end
        local t = timers[best]
        clock = math.max(clock, t.at)
        if t.every then t.at = t.at + t.every else table.remove(timers, best) end
        t.f()
    end
    clock = target
end
local function setup(o)
    o = o or {}
    Mock.reset()
    clock, timers = 0, {}
    _G.GetTime = function() return clock end
    _G.C_Timer = {
        After = function(s, f) timers[#timers + 1] = { at = clock + math.max(s, 1 / 60), f = f } end, -- After(0): the next frame
        NewTicker = function(s, f) local t = { at = clock + s, every = s, f = f }; t.Cancel = function() t.dead = true end; timers[#timers + 1] = t; return t end,
    }
    _G.CreateFrame = nil
    _G.InCombatLockdown = function() return o.combat or false end
    _G.IsInGroup = function() return o.group or false end
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return o.group and 5 or 0 end
    _G.UnitExists = function(u) return o.group and u:match("^party%d$") ~= nil end
    _G.UnitAffectingCombat = function(u) return (o.fighting or {})[u] or false end
    _G.IsInInstance = function() return o.instance or false, o.instance and "party" or "none" end
    _G.TorporSimDB = {}
    o.printed = {}
    _G.print = function(s) o.printed[#o.printed + 1] = s end
    local ns = Mock.load("Diagnostics", "Governor")
    return ns.Governor, ns, o
end
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

---------------------------------------------------------------- detector
function T.test_encounter_start_quiets_at_once()
    local G = setup()
    G.OnEvent("ENCOUNTER_START", 1234, "X", 1, 5)
    local q, r = G.Quiet()
    eq(q, true); eq(r, "encounter"); eq(G.MayComm(), false); eq(G.Encounter().id, 1234)
end

function T.test_tail_three_seconds_after_end()
    local G = setup()
    local ran = 0
    G.OnEvent("ENCOUNTER_START", 1, "X", 1, 5)
    G.Scan("bags", function() ran = ran + 1 end)
    G.OnEvent("ENCOUNTER_END", 1, "X", 1, 5, 1)
    advance(2.9); eq(G.Quiet(), true, "2.9 s"); eq(ran, 0)
    advance(0.2); eq(G.Quiet(), false, "3.1 s")
    advance(0.1); eq(ran, 1, "held work released once")
    advance(5); eq(ran, 1)
end

function T.test_new_pull_during_tail_cancels_release()
    local G, _, o = setup()
    local ran = 0
    G.OnEvent("ENCOUNTER_START", 1); G.Scan("bags", function() ran = ran + 1 end)
    G.OnEvent("ENCOUNTER_END", 1); advance(2)
    o.combat = true; G.OnEvent("PLAYER_REGEN_DISABLED")
    advance(5)
    eq(G.Quiet(), true); eq(ran, 0)
end

function T.test_wipe_keeps_quiet_until_encounter_end()
    local G = setup()
    G.OnEvent("ENCOUNTER_START", 1)
    G.OnEvent("PLAYER_REGEN_DISABLED"); G.OnEvent("PLAYER_REGEN_ENABLED")
    advance(10)
    local q, r = G.Quiet()
    eq(q, true); eq(r, "encounter")
end

function T.test_encounter_cap_closes_after_twenty_minutes_idle()
    local G, ns = setup()
    G.OnEvent("ENCOUNTER_START", 77)
    advance(1200); eq(G.Quiet(), true, "20 min")
    advance(31); eq(G.Encounter(), nil, "closed")
    advance(4); eq(G.Quiet(), false)
    eq(#TorporSimDB.errors, 1); eq(TorporSimDB.errors[1].module, "Governor")
    assert(ns)
end

function T.test_group_member_combat_detected_by_poll()
    local G, _, o = setup({ group = true, fighting = {} })
    G.OnEvent("PLAYER_ENTERING_WORLD") -- starts the poll (grouped)
    eq(G.Quiet(), false)
    o.fighting.party2 = true
    advance(0.5)
    local q, r = G.Quiet()
    eq(q, true); eq(r, "group-combat")
end

function T.test_secret_combat_flag_counts_as_combat()
    local G, _, o = setup({ group = true, fighting = {} })
    o.fighting.party1 = Mock.SECRET
    G.OnEvent("PLAYER_ENTERING_WORLD")
    eq(G.Quiet(), true)
end

function T.test_solo_open_world_only_holds_toasts()
    local G, _, o = setup()
    o.combat = true; G.OnEvent("PLAYER_REGEN_DISABLED")
    local shown, scanned = 0, 0
    eq(G.Toast(function() shown = shown + 1 end, "x"), false)
    eq(G.MayComm(), true)
    eq(G.Scan("bags", function() scanned = scanned + 1 end), true)
    eq(shown, 0); eq(scanned, 1)
    eq(G.Later(function() scanned = scanned + 10 end), false, "the out-of-combat queue waits in any combat")
    o.combat = false; G.OnEvent("PLAYER_REGEN_ENABLED"); advance(3.2)
    eq(shown, 1); eq(scanned, 11)
end

function T.test_instance_self_combat_holds_everything()
    local G, _, o = setup({ instance = true })
    o.combat = true; G.OnEvent("PLAYER_REGEN_DISABLED")
    eq(G.MayComm(), false)
end

function T.test_restriction_activating_is_quiet()
    local G = setup()
    _G.Enum = { AddOnRestrictionType = { Combat = 0, Encounter = 1, Chat = 5 }, AddOnRestrictionState = { Inactive = 0, Activating = 1, Active = 2 } }
    G.OnEvent("ADDON_RESTRICTION_STATE_CHANGED", 1, 1)
    local q, r = G.Quiet()
    eq(q, true); eq(r, "restriction:Encounter")
    G.OnEvent("ADDON_RESTRICTION_STATE_CHANGED", 1, 0); advance(3.1)
    eq(G.Quiet(), false)
    G.OnEvent("ADDON_RESTRICTION_STATE_CHANGED", 0, 2) -- Combat: not one we key on (PLAYER_REGEN covers it)
    eq(G.Quiet(), false)
    _G.Enum = nil
end

function T.test_loading_screen_closes_open_encounter()
    local G = setup()
    G.OnEvent("ENCOUNTER_START", 1)
    G.OnEvent("PLAYER_LEAVING_WORLD")
    eq(G.Encounter(), nil)
    assert(G.state.tailUntil, "tail started")
end

function T.test_first_roster_event_is_baseline()
    local G = setup()
    G.OnEvent("GROUP_ROSTER_UPDATE")
    eq(#timers, 0, "baseline: nothing scheduled")
    G.OnEvent("GROUP_ROSTER_UPDATE")
    eq(#timers, 1); assert(math.abs(timers[1].at - 0.25) < 1e-9, "re-check at +0.25 s")
end

---------------------------------------------------------------- channels
function T.test_scan_dedupe_by_key()
    local G = setup()
    G.OnEvent("ENCOUNTER_START", 1)
    local n, last = 0, nil
    for i = 1, 3 do G.Scan("bags", function() n = n + 1; last = i end) end
    G.OnEvent("ENCOUNTER_END", 1); advance(4)
    eq(n, 1); eq(last, 3, "the newest request wins")
end

function T.test_scans_release_one_per_frame_after_comm()
    local G, ns = setup()
    local order = {}
    ns.Comm = { QueueSize = function() return 2 end, Pump = function() order[#order + 1] = "comm" end }
    G.OnEvent("ENCOUNTER_START", 1)
    G.Scan("a", function() order[#order + 1] = "a" end); G.Scan("b", function() order[#order + 1] = "b" end)
    G.Toast(function() order[#order + 1] = "toast" end, "t")
    G.OnEvent("ENCOUNTER_END", 1); advance(3.01)
    eq(table.concat(order, ","), "comm,a", "one scan in the release frame")
    advance(0.02); eq(table.concat(order, ","), "comm,a,b", "the next scan in the next frame")
    advance(0.05); eq(table.concat(order, ","), "comm,a,b,toast", "then the toast")
end

function T.test_toast_cap_newest_three()
    local G, _, o = setup()
    G.OnEvent("ENCOUNTER_START", 1)
    local shown = {}
    for i = 1, 5 do G.Toast(function() shown[#shown + 1] = i end, "line " .. i) end
    G.OnEvent("ENCOUNTER_END", 1); advance(3.1)
    eq(table.concat(shown, ","), "5", "newest first")
    advance(1.5); advance(1.5)
    eq(table.concat(shown, ","), "5,4,3")
    eq(table.concat(o.printed, ","), "line 1,line 2")
end

function T.test_toasts_wait_while_grouped()
    local G, _, o = setup({ group = true })
    local n = 0
    eq(G.Toast(function() n = n + 1 end, "x"), false)
    o.group = false; G.OnEvent("GROUP_ROSTER_UPDATE"); G.OnEvent("GROUP_ROSTER_UPDATE"); advance(0.3)
    eq(n, 1)
end

function T.test_click_is_never_held()
    local G = setup()
    G.OnEvent("ENCOUNTER_START", 1)
    local n = 0
    eq(G.Scan("click", function() n = n + 1 end, true), true)
    eq(G.Toast(function() n = n + 1 end, "john", true), true)
    eq(n, 2)
end

function T.test_downtime_and_action_lock()
    local G = setup()
    _G.UnitOnTaxi = function() return false end; _G.IsResting = function() return false end
    eq(G.Downtime(), false, "solo in the open world is not downtime")
    _G.IsResting = function() return true end
    eq(G.Downtime(), true)
    G.OnEvent("ENCOUNTER_START", 1); eq(G.Downtime(), false)
    eq(G.CanAct(), true); G.Acted(); eq(G.CanAct(), false); advance(2); eq(G.CanAct(), true)
end

---------------------------------------------------------------- breaker
local function bad() error("TorporSim test boom") end

function T.test_breaker_trips_after_three_in_sixty()
    local G = setup()
    local n = 0
    local f = G.wrap("Rolls", function() n = n + 1; bad() end)
    f(); advance(10); f(); advance(10); f()
    eq(G.breakers.Rolls.state, "open")
    f(); eq(n, 3, "4th call skipped")
    eq(#TorporSimDB.errors, 1); eq(TorporSimDB.errors[1].trips, 1); eq(TorporSimDB.errors[1].module, "Rolls")
    eq(#G.Paused(), 1); eq(G.Paused()[1].name, "Rolls")
end

function T.test_breaker_two_errors_do_not_trip()
    local G = setup()
    local f = G.wrap("Market", bad)
    f(); advance(70); f()
    eq(G.breakers.Market.state, "closed")
end

function T.test_wrap_passes_arguments_and_results()
    local G = setup()
    local f = G.wrap("Browse", function(a, b) return a + b, "x" end)
    local r, s = f(2, 3)
    eq(r, 5); eq(s, "x")
end

function T.test_half_open_success_closes()
    local G = setup()
    local fail = true
    local f = G.wrap("Craft", function() if fail then bad() end end)
    f(); f(); f()
    eq(G.breakers.Craft.state, "open")
    fail = false; advance(121); f()
    eq(G.breakers.Craft.state, "closed")
end

function T.test_half_open_failure_doubles_wait()
    local G = setup()
    local n = 0
    local f = G.wrap("Farms", function() n = n + 1; bad() end)
    f(); f(); f()
    advance(121); f(); eq(n, 4); eq(G.breakers.Farms.state, "open")
    advance(179); f(); eq(n, 4, "t=300: skipped")
    advance(62); f(); eq(n, 5, "t=362: tried again")
end

function T.test_zone_change_half_opens()
    local G = setup()
    local f = G.wrap("Tracker", bad)
    f(); f(); f()
    G.OnEvent("ZONE_CHANGED_NEW_AREA")
    f(); eq(G.breakers.Tracker.opens, 2, "retried at once after the zone change, failed again")
end

function T.test_core_module_never_opens()
    local G = setup()
    local f = G.wrap("Settings", bad)
    for _ = 1, 10 do f() end
    eq(G.breakers.Settings.state, "closed")
    eq(#TorporSimDB.errors, 1); eq(TorporSimDB.errors[1].count, 10)
end

function T.test_onupdate_hidden_when_open()
    local G = setup()
    local hidden, stopped, n = 0, 0, 0
    local frame = { Hide = function() hidden = hidden + 1 end }
    local f = G.wrap("JournalView", function() n = n + 1; bad() end, frame)
    G.OnStop("JournalView", function() stopped = stopped + 1 end)
    f(); f(); f(); f(); f()
    eq(hidden, 1); eq(stopped, 1); eq(n, 3)
end

function T.test_dev_command_forces_one_failure()
    local G = setup()
    _G.C_AddOns = { GetAddOnMetadata = function() return "4.20.0-dev" end }
    local n = 0
    local f = G.wrap("Rolls", function() n = n + 1 end)
    eq(G.Command("fail Rolls"), true)
    f(); eq(n, 0); eq(#TorporSimDB.errors, 1)
    f(); eq(n, 1)
    _G.C_AddOns = { GetAddOnMetadata = function() return "4.20.0" end }
    eq(G.Command("fail Rolls"), false, "off in release builds")
    _G.C_AddOns = nil
end

function T.test_bug_report_lists_paused_parts_first()
    local G, ns = setup()
    local f = G.wrap("Rolls", bad)
    f(); f(); f()
    local r = ns.Diagnostics.Report()
    local p, e = r:find("1 part paused after errors", 1, true), r:find("error(s), newest first", 1, true)
    assert(p and e and p < e, r)
    assert(r:find("Rolls: paused, 1 trip", 1, true), r)
    eq(ns.Diagnostics.PausedLine(), "1 part paused after errors (/tsim bug)")
    G.breakers.Rolls.state = "closed"
    eq(ns.Diagnostics.PausedLine(), nil, "none paused: no line")
end

-- every non-core module in the brief runs its event entry points through its own breaker
function T.test_non_core_modules_wrap_their_entry_points()
    for _, m in ipairs({ "Rolls", "Tracker", "JournalView", "Market", "Browse", "Craft", "Farms" }) do
        local src = assert(io.open(Mock.addon_dir .. "/" .. m .. ".lua")):read("*a")
        assert(src:find('GW("' .. m .. '", function', 1, true), m .. ": no Governor.wrap entry point")
        assert(src:find("ns.Governor.wrap", 1, true), m)
    end
end

function T.test_rolls_event_errors_open_its_breaker()
    local G, ns = setup()
    local script
    _G.CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, k, fn) if k == "OnEvent" then script = fn end end } end
    ns = Mock.load("Diagnostics", "Settings", "Rolls")
    G = ns.Governor
    ns.Rolls.OnEvent = function() error("TorporSim rolls boom") end
    for _ = 1, 3 do script(nil, "START_LOOT_ROLL", 1) end
    eq(G.breakers.Rolls.state, "open")
    _G.CreateFrame = nil
end

-- a refresh timer that fires while Craft's breaker is open must not leave the debounce flag set: after the half-open retry the
-- dock refreshes again (else it stays frozen for the session)
function T.test_craft_refresh_recovers_after_breaker()
    local G, ns = setup()
    local script
    local function obj() return setmetatable({}, { __index = function() return function() return obj() end end }) end
    _G.CreateFrame = function()
        local f = obj()
        local tse
        f.RegisterEvent = function(_, e) if e == "TRADE_SKILL_SHOW" then tse = true end end
        f.SetScript = function(_, k, fn) if tse and k == "OnEvent" then script = fn end end
        return f
    end
    _G.TradeSkillFrame = obj()
    ns = Mock.load("Diagnostics", "Craft")
    G = ns.Governor
    local refreshed = 0
    ns.Craft.Refresh = function() refreshed = refreshed + 1 end
    script(nil, "TRADE_SKILL_SHOW") -- mounts, schedules a refresh in 0.3 s
    local boom = G.wrap("Craft", bad)
    boom(); boom(); boom() -- other Craft errors trip the breaker before the timer fires
    eq(G.breakers.Craft.state, "open")
    advance(0.4); eq(refreshed, 0, "skipped while open")
    advance(121)
    script(nil, "TRADE_SKILL_UPDATE"); advance(0.4)
    eq(refreshed, 1, "refreshes again after the retry")
    _G.CreateFrame, _G.TradeSkillFrame = nil, nil
end

-- a scan routed through the scan channel: the character snapshot after bag/money/gear events waits for the fight to end
function T.test_chars_snapshot_waits_for_quiet()
    local G, ns = setup()
    local script
    _G.CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, k, fn) if k == "OnEvent" then script = fn end end } end
    ns = Mock.load("Diagnostics", "Json", "Chars")
    _G.CreateFrame = nil
    G = ns.Governor
    local saves = 0
    ns.Chars.Save = function() saves = saves + 1 end
    ns.Chars.Nudge = function() end
    G.OnEvent("ENCOUNTER_START", 1)
    script(nil, "BAG_UPDATE_DELAYED"); advance(3.5)
    eq(saves, 0, "held during the encounter")
    script(nil, "PLAYER_MONEY"); advance(3.5)
    G.OnEvent("ENCOUNTER_END", 1); advance(3.2)
    eq(saves, 1, "one snapshot after the tail (deduped by key)")
end

return T
