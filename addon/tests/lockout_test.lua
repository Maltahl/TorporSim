-- Instance lockout tracker (Lockouts.lua, F041; specs lockout-tracker.md + naowh-instance-tracker.md): the account-wide 5-per-hour
-- counter anchored on leave time, reload/ghost/copy-merge rules, reset and cap lines from the client's format strings, saved
-- lockouts per character with an absolute reset time, the warn-at-N line once per character.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local NOW
local function setup(o)
    o = o or {}
    Mock.reset({ name = o.name })
    NOW = 100000
    _G.time = function() return NOW end
    _G.C_Timer, _G.CreateFrame = nil, nil
    _G.IsInInstance = function() return o.inside ~= false, o.itype or "party" end
    _G.GetInstanceInfo = function() return o.iname or "The Deadmines", o.itype or "party", 1, "Normal", 5, 0, false, o.mapId or 36 end
    _G.UnitIsGhost = function() return false end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.INSTANCE_RESET_SUCCESS = "%s has been reset."
    _G.INSTANCE_RESET_FAILED = "Cannot reset %s.  There are players still inside the instance."
    _G.INSTANCE_RESET_FAILED_OFFLINE = "Cannot reset %s.  There are players offline in your party."
    _G.TRANSFER_ABORT_TOO_MANY_INSTANCES = "You have entered too many instances recently."
    _G.TorporSimDB = o.db or {}
    _G.TorporSimCharDB = {}
    local printed = {}
    local ns = Mock.load("Lockouts")
    _G.print = function(s) printed[#printed + 1] = s end
    return ns.Lockouts, printed, ns
end
local function row(char, inAt, outAt, kind, copy) return { char = char or "Torpor-Realm", name = "The Deadmines", kind = kind or "party", inAt = inAt, outAt = outAt or 0, copy = copy } end
local function guid(copy, npc) return "Creature-0-4170-36-" .. copy .. "-" .. (npc or 639) .. "-0000123456" end

function T.test_hour_window_anchors_on_leave()
    local LK = setup()
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 3900, NOW - 3500), row(nil, NOW - 3400, NOW - 3000), row(nil, NOW - 900, NOW - 200), row(nil, NOW - 300, NOW - 100), row(nil, NOW - 90, NOW - 50) } }
    local n, free = LK.Count()
    assert(n == 5, n); assert(free == 100, free)
end

function T.test_inside_row_counts_by_entry_and_below_cap_is_now()
    local LK = setup()
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 10, 0) } }
    local n, free = LK.Count()
    assert(n == 1 and free == 0, n .. " " .. free)
    assert(LK.Status() == "Instances this hour: 1/5", LK.Status())
end

function T.test_hour_sums_all_characters_and_pvp_not_counted()
    local LK = setup()
    _G.TorporSimDB.lockouts = { entries = { row("Alt-Realm", NOW - 100, NOW - 60), row(nil, NOW - 50, NOW - 40), row(nil, NOW - 30, NOW - 20, "pvp") } }
    assert(LK.Count() == 2)
end

function T.test_daily_cap_off_by_default()
    local LK = setup()
    local e = {}
    for i = 1, 40 do e[i] = row(nil, NOW - 4000 - i * 100, NOW - 3700 - i * 100) end
    _G.TorporSimDB.lockouts = { entries = e }
    assert(LK.Count() == 0)
end

function T.test_enter_adds_row_reload_inside_adds_none()
    local LK = setup()
    LK.EnterWorld(true, false)
    assert(#LK.Entries() == 1 and LK.Entries()[1].name == "The Deadmines" and LK.Entries()[1].outAt == 0)
    LK.EnterWorld(false, true)
    assert(#LK.Entries() == 1, "a reload inside is no new instance")
end

function T.test_ghost_reentry_not_counted_and_corpse_run_keeps_row_open()
    local LK = setup()
    LK.EnterWorld(true, false)
    _G.UnitIsGhost = function() return true end
    _G.IsInInstance = function() return false, "none" end
    LK.LeavingWorld()
    LK.EnterWorld(false, false) -- released at the graveyard outside
    assert(LK.Entries()[1].outAt == 0, "a ghost outside has not left")
    NOW = NOW + 3
    _G.IsInInstance = function() return true, "party" end
    LK.EnterWorld(false, false)
    assert(#LK.Entries() == 1, "corpse run back in: same row")
end

function T.test_live_exit_sets_leave_time()
    local LK = setup()
    LK.EnterWorld(true, false)
    NOW = NOW + 600
    _G.IsInInstance = function() return false, "none" end
    LK.EnterWorld(false, false)
    assert(LK.Entries()[1].outAt == NOW)
end

function T.test_same_copy_merges()
    local LK, printed = setup()
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 900, NOW - 300, "party", "4711") } }
    LK.EnterWorld(false, false)
    assert(#LK.Entries() == 2)
    LK.Sample(guid("4711"))
    assert(#LK.Entries() == 1, "merged into the previous row")
    assert(LK.Entries()[1].outAt == 0, "back inside")
    assert(LK.Count() == 1)
    assert(LK.Status():find("same instance, not counted", 1, true), LK.Status())
end

function T.test_new_copy_kept()
    local LK = setup()
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 900, NOW - 300, "party", "4711") } }
    LK.EnterWorld(false, false)
    LK.Sample(guid("5002"))
    assert(#LK.Entries() == 2 and LK.Entries()[1].copy == "5002")
    assert(LK.Count() == 2)
end

function T.test_pet_and_player_guids_ignored()
    local LK = setup()
    LK.EnterWorld(true, false)
    LK.PETS[7555] = true
    LK.Sample(guid("9999", 7555))
    LK.Sample("Player-4170-00ABCDEF")
    LK.Sample("Pet-0-4170-36-9999-416-0100000001")
    assert(LK.Entries()[1].copy == nil)
end

function T.test_secret_guid_ignored()
    local LK = setup()
    LK.EnterWorld(true, false)
    LK.Sample(Mock.SECRET)
    assert(LK.Entries()[1].copy == nil)
end

function T.test_two_samples_needed_to_relabel()
    local LK = setup()
    LK.EnterWorld(true, false)
    LK.Sample(guid("5002", 639))
    LK.Sample(guid("6000", 640))
    assert(LK.Entries()[1].copy == "5002")
    LK.Sample(guid("6000", 641)); LK.Sample(guid("6000", 641))
    assert(LK.Entries()[1].copy == "5002", "the copy id is fixed once set")
end

function T.test_reset_lines_parsed()
    local LK = setup()
    assert(LK.ParseSystem("Deadmines has been reset.") == "reset")
    local k, name = LK.ParseSystem("Cannot reset Deadmines.  There are players still inside the instance.")
    assert(k == "reset" and name == "Deadmines", tostring(k))
    assert(LK.ParseSystem("Cannot reset Deadmines.  There are players offline in your party.") == nil)
    assert(LK.ParseSystem(Mock.SECRET) == nil)
    _G.INSTANCE_RESET_SUCCESS = nil -- the English fallback
    assert(LK.ParseSystem("Deadmines has been reset.") == "reset")
end

function T.test_too_many_instances_prints_once()
    local LK, printed = setup()
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 3400, NOW - 3300), row(nil, NOW - 800, NOW - 200), row(nil, NOW - 700, NOW - 100), row(nil, NOW - 600, NOW - 90), row(nil, NOW - 500, NOW - 80) } }
    LK.System("You have entered too many instances recently.")
    LK.System("You have entered too many instances recently.")
    assert(#printed == 1, #printed)
    assert(printed[1]:find("5/5", 1, true) and printed[1]:find("next free in 5:00", 1, true), printed[1])
end

function T.test_saved_reset_is_absolute_and_pruned()
    local LK = setup()
    _G.GetNumSavedInstances = function() return 2 end
    _G.GetSavedInstanceInfo = function(i)
        if i == 1 then return "Molten Core", 123, 7200, 9, true, false, 0, true, 40, "40 Player", 10, 3 end
        return "Zul'Gurub", 5, 600, 9, false, false, 0, true, 20, "20 Player", 10, 10 -- expired (not locked): not kept
    end
    LK.ReadSaved()
    local s = _G.TorporSimDB.chars["Torpor-Realm"].saved
    assert(s[123] and s[123].resetAt == NOW + 7200 and s[123].done == 3 and s[123].total == 10)
    assert(not s[5])
    _G.TorporSimDB.chars["Alt-Realm"] = { saved = { [9] = { name = "Onyxia's Lair", resetAt = NOW - 1 } } }
    LK.Prune()
    assert(next(_G.TorporSimDB.chars["Alt-Realm"].saved) == nil)
    local lines = LK.SavedLines(_G.TorporSimDB.chars["Torpor-Realm"])
    assert(lines[1] == "Molten Core  3/10  resets in 2h 0m", lines[1])
end

function T.test_warn_once_per_character()
    local LK, printed = setup()
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 900, NOW - 300), row(nil, NOW - 800, NOW - 200), row(nil, NOW - 700, NOW - 100) } }
    LK.EnterWorld(false, false) -- the 4th: 1 left, warn at 1
    assert(#printed == 1 and printed[1]:find("1 new instance left this hour", 1, true), printed[1])
    _G.IsInInstance = function() return false, "none" end
    LK.EnterWorld(false, false)
    _G.IsInInstance = function() return true, "party" end
    _G.GetInstanceInfo = function() return "Wailing Caverns", "party", 1, "Normal", 5, 0, false, 43 end
    LK.EnterWorld(false, false) -- the 5th
    assert(#printed == 1, "warned once")
end

function T.test_last_instance_warning_says_when_next_frees()
    local LK, printed = setup()
    _G.TorporSimDB.lockouts = { warnAt = 0, entries = { row(nil, NOW - 3000, NOW - 2900), row(nil, NOW - 800, NOW - 200), row(nil, NOW - 700, NOW - 100), row(nil, NOW - 600, NOW - 90) } }
    LK.EnterWorld(false, false) -- the 5th: none left
    assert(#printed == 1 and printed[1]:find("(5/5), next free in 11:40", 1, true), printed[1])
end

function T.test_big_numbers_no_percent_d()
    local LK = setup()
    assert(LK.Dur(3e9):find("h", 1, true))
end

function T.test_instance_to_instance_closes_the_old_row()
    local LK = setup()
    LK.EnterWorld(true, false)
    _G.GetInstanceInfo = function() return "Scarlet Monastery", "party", 1, "Normal", 5, 0, false, 189 end
    NOW = NOW + 60
    LK.EnterWorld(false, false)
    assert(#LK.Entries() == 2 and LK.Entries()[2].outAt == NOW)
end

function T.test_copy_and_reset_reach_the_run_tracker()
    local LK, _, ns = setup()
    local got = {}
    ns.Tracker = { Copy = function(c) got[#got + 1] = "copy " .. c end, Reset = function() got[#got + 1] = "reset" end }
    _G.TorporSimDB.lockouts = { entries = { row(nil, NOW - 900, NOW - 300, "party", "4711") } }
    LK.EnterWorld(false, false)
    LK.Sample(guid("4711"))
    LK.System("Deadmines has been reset.")
    assert(got[1] == "copy 4711" and got[2] == "reset", table.concat(got, ","))
end

return T
