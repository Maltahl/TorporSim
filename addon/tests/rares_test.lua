-- F204 rare half + merged F233 (Rares.lua, spec naowh-rare-hunter.md): rares per zone with killed marks, kill counting (target death
-- not tapped, looted corpse, once per creature), manual tick, the rare-nearby alert (classification first, secrets skipped, once per
-- 300 s, killed ones only with the option), the Target button (secure, never touched in combat), never SetRaidTarget, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local RARES = { ["Elwynn Forest"] = { { id = 61, n = "Thuros Lightfingers", lv = "11", sp = { { 52.7, 58.9 } } }, { id = 79, n = "Narg the Taskmaster", lv = "10", sp = { { -1, -1 } } } },
    Westfall = { { id = 573, n = "Foe Reaper 4000", lv = "20", e = 1, sp = { { 44, 40 } } } } }
local function guid(id, spawn) return "Creature-0-1-2-3-" .. id .. "-" .. (spawn or "00AA") end
local U, clock, calls, sounds
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimCharDB = {}
    _G.TorporSimDB = { settings = o.settings or { rareAlert = true } }
    clock = 1000
    calls = {}
    sounds = 0
    U = {}
    _G.GetTime = function() return clock end
    _G.time = function() return clock end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.UnitClassification = function(u) calls[#calls + 1] = "class"; return U[u] and U[u].cls or "normal" end
    _G.UnitGUID = function(u) calls[#calls + 1] = "guid"; return U[u] and U[u].guid end
    _G.UnitName = function(u) calls[#calls + 1] = "name"; return U[u] and U[u].name end
    _G.UnitIsDead = function(u) return U[u] and U[u].dead or false end
    _G.UnitIsFriend = function(_, u) return U[u] and U[u].friend or false end
    _G.UnitIsTapDenied = function(u) return U[u] and U[u].tapped or false end
    _G.UnitExists = function(u) return U[u] ~= nil end
    _G.SetRaidTarget = function() error("SetRaidTarget is protected on Forever") end
    _G.PlaySound = function() sounds = sounds + 1 end
    _G.IsInInstance = function() return o.instance ~= nil, o.instance or "none" end
    local ns = Mock.load("Json", "Settings", "Tools", "Rares")
    ns.GD = { Data = function() return { rares = { z = RARES } } end }
    return ns.Rares, ns
end
local function rare(u, id, x) U[u] = { cls = x and x.cls or "rare", guid = x and x.guid or guid(id), name = x and x.name or "Thuros Lightfingers", dead = x and x.dead, tapped = x and x.tapped, friend = x and x.friend } end

function T.test_zones_and_counts()
    local R = setup()
    local zs = R.Zones()
    eq(#zs, 2); eq(zs[1], "Elwynn Forest")
    eq(#R.Zone("Elwynn Forest"), 2)
    local k, n = R.Count("Elwynn Forest"); eq(k, 0); eq(n, 2)
    assert(R.Known(RARES["Elwynn Forest"][1]) and not R.Known(RARES["Elwynn Forest"][2]), "-1,-1 = location not known")
end

function T.test_target_death_counts_once_when_not_tapped()
    local R = setup()
    rare("target", 61, { dead = true })
    assert(R.OnTargetHealth())
    eq(R.Killed(61), 1)
    assert(not R.OnTargetHealth(), "same creature again")
    eq(R.Killed(61), 1)
    eq((R.Count("Elwynn Forest")), 1)
end

function T.test_tapped_target_no_kill()
    local R = setup()
    rare("target", 61, { dead = true, tapped = true })
    assert(not R.OnTargetHealth())
    eq(R.Killed(61), nil)
end

function T.test_loot_corpse_counts_and_same_guid_after_reload_does_not()
    local R = setup()
    _G.GetLootSourceInfo = function() return guid(61, "BEEF") end
    assert(R.OnLoot()); eq(R.Killed(61), 1)
    assert(not R.OnLoot(), "re-loot after /reload: the stored guid")
    _G.GetLootSourceInfo = function() return guid(99999) end
    assert(not R.OnLoot(), "not a rare")
end

function T.test_manual_tick_zero_then_untick()
    local R = setup()
    R.Tick(61, true); eq(R.Killed(61), 0)
    R.Tick(61, false); eq(R.Killed(61), nil)
end

function T.test_alert_once_per_300s()
    local R = setup()
    rare("mouseover", 61)
    assert(R.Sighting("mouseover"), "first sighting")
    assert(not R.Sighting("mouseover"), "within 300 s")
    clock = clock + 301
    assert(R.Sighting("mouseover"), "after 300 s")
end

function T.test_killed_rare_no_alert_unless_option()
    local R = setup()
    R.Tick(61, true)
    rare("target", 61)
    assert(not R.Sighting("target"))
    R = setup({ settings = { rareAlert = true, rareAlertKilled = true } })
    R.Tick(61, true); rare("target", 61)
    assert(R.Sighting("target"))
end

function T.test_alert_off_by_default()
    local R = setup({ settings = {} })
    rare("target", 61)
    assert(not R.Sighting("target"))
end

function T.test_classification_checked_before_name()
    local R = setup()
    U.nameplate1 = { cls = "normal", guid = guid(5), name = "Kobold" }
    assert(not R.Sighting("nameplate1"))
    eq(#calls, 1, "one classification call, nothing else"); eq(calls[1], "class")
end

function T.test_secret_guid_skipped()
    local R = setup()
    rare("target", 61, { guid = Mock.SECRET })
    assert(not R.Sighting("target"))
    rare("target", 61, { cls = Mock.SECRET })
    assert(not R.Sighting("target"))
end

function T.test_friendly_and_dead_no_alert()
    local R = setup()
    rare("target", 61, { friend = true }); assert(not R.Sighting("target"))
    rare("target", 61, { dead = true }); assert(not R.Sighting("target"))
end

function T.test_unknown_rare_still_alerts_by_classification()
    local R = setup()
    rare("target", 4242, { cls = "rareelite", name = "New Thing" })
    local x = R.Sighting("target")
    assert(x and x.n == "New Thing" and x.id == 4242)
end

function T.test_sound_quiet_in_dungeon_by_default()
    local R = setup({ settings = { rareAlert = true, rareAlertSound = true }, instance = "party" })
    assert(not R.SoundOK())
    R = setup({ settings = { rareAlert = true, rareAlertSound = true }, instance = "pvp" })
    assert(R.SoundOK(), "battlegrounds count as outside")
    R = setup({ settings = { rareAlert = true } })
    assert(not R.SoundOK(), "sound off by default")
end

function T.test_target_macro_never_marks()
    local R = setup()
    local m = R.Macro("Thuros Lightfingers")
    assert(m:find("/cleartarget", 1, true) and m:find("/targetexact Thuros Lightfingers", 1, true))
    assert(not m:find("/tm", 1, true) and not m:lower():find("raidtarget", 1, true))
end

function T.test_secure_button_not_touched_in_combat()
    local R = setup()
    local made, attrs = 0, 0
    _G.UIParent = {}
    _G.CreateFrame = function()
        made = made + 1
        local b = {}
        setmetatable(b, { __index = function() return function() end end })
        b.SetAttribute = function() attrs = attrs + 1 end
        return b
    end
    Mock.combat = true
    eq(R.TargetButton("Thuros Lightfingers"), nil)
    eq(made, 0); eq(attrs, 0)
    Mock.combat = false
    assert(R.TargetButton("Thuros Lightfingers"))
    assert(made == 1 and attrs > 0)
    Mock.combat = false
end

function T.test_john_tools()
    local R, ns = setup()
    R.Tick(61, true)
    local z = ns.Tools.reg["rares.zone"].run({ zone = "Elwynn Forest" })
    eq(z.killed, 1); eq(z.total, 2); eq(z.left[1], "Narg the Taskmaster")
    assert(ns.Tools.reg["rares.mark"].kind == "action")
    ns.Tools.reg["rares.mark"].run({ id = 79, killed = true })
    eq(R.Killed(79), 0)
end

return T
