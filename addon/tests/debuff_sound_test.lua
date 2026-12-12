-- F213 Raid.lua: raid debuff sounds via C_UnitAuras.AddAuraSound / RemoveAuraSound (naowh-raid-tools.md s2, s4: register out of combat on raid zone-in).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local fake
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(over)
    over = over or {}
    Mock.reset()
    _G.print = function() end
    fake = { combat = false, itype = over.itype or "raid", adds = {}, removes = {}, failAdd = over.failAdd }
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = { debuffSound = over.on ~= false } }, {}
    _G.InCombatLockdown = function() return fake.combat end
    _G.IsInInstance = function() return fake.itype ~= "none", fake.itype end
    _G.C_UnitAuras = nil
    if not over.noApi then
        _G.C_UnitAuras = { AddAuraSound = function(...)
            if fake.failAdd then error("restricted", 0) end
            fake.adds[#fake.adds + 1] = { ... }; return true
        end, RemoveAuraSound = function(...) fake.removes[#fake.removes + 1] = { ... } end }
    end
    local ns = Mock.load("Json", "Settings", "Tools", "Raid")
    ns.Tools.Register("x.y", { kind = "read", run = function() end }) -- registry alive
    return ns.Raid, ns
end

function T.test_zone_in_registers_each_spell_once()
    local R = setup()
    assert(R.DebuffAdd(1234)); assert(R.DebuffAdd(5678))
    R.DebuffZone()
    eq(#fake.adds, 2, "two sounds registered")
    R.DebuffZone()
    eq(#fake.adds, 2, "no duplicates on a second zone event")
end

function T.test_leave_removes()
    local R = setup()
    R.DebuffAdd(1234); R.DebuffZone()
    fake.itype = "none"; R.DebuffZone()
    eq(#fake.removes, 1, "removed on leave")
    eq(R.DebuffState().registered, 0)
end

function T.test_not_in_combat_and_retry_after()
    local R = setup()
    fake.combat = true
    R.DebuffAdd(1234); R.DebuffZone()
    eq(#fake.adds, 0, "nothing in combat")
    fake.combat = false; R.DebuffOnEvent("PLAYER_REGEN_ENABLED")
    eq(#fake.adds, 1, "registered when combat ends")
end

function T.test_setting_off_and_non_raid_do_nothing()
    local R = setup({ on = false }); R.DebuffAdd(1); R.DebuffZone(); eq(#fake.adds, 0)
    R = setup({ itype = "party" }); R.DebuffAdd(1); R.DebuffZone(); eq(#fake.adds, 0)
end

function T.test_api_absent_or_restricted_never_errors()
    local R = setup({ noApi = true }); R.DebuffAdd(1); assert(pcall(R.DebuffZone)); eq(R.DebuffState().api, false)
    R = setup({ failAdd = true }); R.DebuffAdd(1); assert(pcall(R.DebuffZone)); eq(R.DebuffState().registered, 0)
end

function T.test_add_validates()
    local R = setup()
    assert(not R.DebuffAdd(0)); assert(not R.DebuffAdd("x")); assert(not R.DebuffAdd(1.5))
    assert(R.DebuffAdd(7)); assert(R.DebuffAdd(7)); eq(#R.DebuffList(), 1)
    assert(R.DebuffRemove(7)); eq(#R.DebuffList(), 0)
end

function T.test_john_tools_and_setting()
    local _, ns = setup()
    for _, n in ipairs({ "raid.debuffsound_add", "raid.debuffsound_remove", "raid.debuffsound_list" }) do assert(ns.Tools.reg[n], n) end
    assert(ns.Settings.Defaults().debuffSound == false)
end

function T.test_add_capped_at_40()
    local R = setup()
    for i = 1, 40 do assert(R.DebuffAdd(i)) end
    assert(not R.DebuffAdd(41), "full list refuses")
    assert(R.DebuffAdd(5), "existing id still ok")
    eq(#R.DebuffList(), 40)
end

function T.test_setting_toggle_applies_in_raid()
    local R, ns = setup({ on = false })
    R.DebuffAdd(1234); R.DebuffZone(); eq(#fake.adds, 0)
    ns.Settings.Set("debuffSound", true)
    eq(#fake.adds, 1, "enabling registers now")
    R.DebuffAdd(99)
    eq(#fake.adds, 2, "a new spell registers now")
    ns.Settings.Set("debuffSound", false)
    eq(#fake.removes, 2, "disabling removes registered sounds")
    eq(R.DebuffState().registered, 0)
end

function T.test_remove_in_combat_cleans_up_after()
    local R = setup()
    R.DebuffAdd(1234); R.DebuffZone(); eq(R.DebuffState().registered, 1)
    fake.combat = true
    assert(R.DebuffRemove(1234))
    eq(R.DebuffState().retry, true, "retry set")
    fake.combat = false; R.DebuffOnEvent("PLAYER_REGEN_ENABLED")
    eq(#fake.removes, 1, "stale registration removed")
    eq(R.DebuffState().registered, 0)
end

function T.test_zone_drops_stale_registration_when_still_in_raid()
    local R = setup()
    R.DebuffAdd(1); R.DebuffAdd(2); R.DebuffZone()
    R.DebuffRemove(1)
    R.DebuffAdd(2); R.DebuffZone()
    eq(R.DebuffState().registered, 1)
end

function T.test_reads_do_not_write_savedvariables()
    local R = setup()
    R.DebuffList(); R.DebuffState()
    eq(_G.TorporSimDB.raidDebuffSounds, nil, "no empty table on read")
end
return T
