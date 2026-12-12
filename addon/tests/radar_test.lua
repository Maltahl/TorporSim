-- F079 (Radar.lua, spec naowh-pvp.md section 5 "Nearby enemies"): enemy player sightings by nameplate/target/mouseover keyed by GUID, open world
-- only, every identity value guarded, non-guild players shown only as "Non-guild <Class>", KOS list account-wide and bounded, the cap 8,
-- 5 min expiry, alert once, no "targets you" warning, John tools without GUIDs.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local U, clock, lines, sounds, instance
local function setup(o)
    o = o or {}
    Mock.reset()
    lines = {}
    _G.print = function(...) lines[#lines + 1] = table.concat({ ... }, " ") end
    _G.CreateFrame = nil
    _G.TorporSimDB = { settings = o.settings or { radar = true } }
    _G.TorporSimCharDB = {}
    clock, sounds, instance, U = 1000, 0, "none", {}
    _G.GetTime = function() return clock end
    _G.time = function() return clock end
    _G.IsInInstance = function() return instance ~= "none", instance end
    _G.PlaySound = function() sounds = sounds + 1 end
    _G.UnitIsPlayer = function(u) return U[u] and U[u].player ~= false end
    _G.UnitIsFriend = function(_, u) return U[u] and U[u].friend or false end
    _G.UnitIsEnemy = function(_, u) return U[u] and U[u].friend ~= true end
    _G.UnitGUID = function(u) return U[u] and U[u].guid end
    _G.UnitClass = function(u) return U[u] and U[u].class, U[u] and U[u].class and string.upper(U[u].class) end
    _G.UnitName = function(u) return U[u] and U[u].name end
    _G.UnitLevel = function(u) return U[u] and U[u].lvl or 60 end
    _G.UnitIsInMyGuild = function(u) return U[u] and U[u].guild or false end
    _G.UnitExists = function(u) return U[u] ~= nil end
    local ns = Mock.load("Json", "Settings", "Tools", "Radar")
    return ns.Radar, ns
end
local function enemy(u, n, cls, x) U[u] = { guid = "Player-1-" .. n, name = "Ash", class = cls or "Rogue", lvl = 60 }; for k, v in pairs(x or {}) do U[u][k] = v end end

function T.test_nearby_keyed_by_guid()
    local R = setup()
    enemy("nameplate1", "A"); enemy("nameplate2", "B")
    assert(R.OnSighting("nameplate1", "nameplate1")); assert(R.OnSighting("nameplate2", "nameplate2"))
    eq(#R.List(), 2, "two Ash, two GUIDs")
    R.OnSighting("nameplate1", "nameplate1")
    eq(#R.List(), 2, "same guid again")
end

function T.test_secret_guid_skipped_and_guarded()
    local R = setup()
    enemy("nameplate1", "A")
    _G.issecretvalue = function(v) return v == "Player-1-A" end
    eq(R.OnSighting("nameplate1", "nameplate1"), nil)
    eq(#R.List(), 0)
    _G.issecretvalue = nil
    enemy("target", "C"); _G.UnitClass = function() error("boom") end
    eq(R.OnSighting("target"), nil, "an erroring API skips the sighting")
end

function T.test_off_by_default_and_not_friends_or_npcs()
    local R = setup({ settings = {} })
    enemy("target", "A"); eq(R.OnSighting("target"), nil, "radar off")
    R = setup()
    enemy("target", "A", "Rogue", { friend = true }); eq(R.OnSighting("target"), nil, "friendly")
    enemy("mouseover", "B", "Rogue", { player = false }); eq(R.OnSighting("mouseover"), nil, "npc")
    eq(#R.List(), 0)
end

function T.test_open_world_only_and_instance_empties()
    local R = setup()
    enemy("target", "A"); R.OnSighting("target"); eq(#R.List(), 1)
    instance = "party"
    eq(R.OnSighting("target"), nil, "instance drops the event")
    R.OnEvent("PLAYER_ENTERING_WORLD")
    eq(#R.List(), 0, "instance empties")
    instance = "pvp"; enemy("target", "B")
    eq(R.OnSighting("target"), nil, "battleground is not open world")
end

function T.test_non_guild_label_and_no_name_stored()
    local R = setup()
    enemy("target", "A", "Mage"); R.OnSighting("target")
    eq(R.List()[1].label, "Non-guild Mage")
    R.AddKos("target")
    local blob = require and "" or ""
    for g, v in pairs(_G.TorporSimDB.kos) do assert(not tostring(v):find("Ash"), "no player name saved: " .. tostring(v)) end
    assert(R.IsKos("Player-1-A"))
    enemy("nameplate1", "G", "Priest", { guild = true }); R.OnSighting("nameplate1", "nameplate1")
    local found
    for _, e in ipairs(R.List()) do if e.guid == "Player-1-G" then found = e end end
    eq(found.label, "Non-guild Priest", "no name is ever shown, whatever the guild flag says")
end

function T.test_expire_5min_cap_8_order()
    local R = setup()
    for i = 1, 10 do
        local u = "nameplate" .. i
        enemy(u, "P" .. i); R.OnSighting(u, u); clock = clock + 1
    end
    eq(#R.List(), 8, "cap 8")
    enemy("target", "K"); R.OnSighting("target"); R.AddKos("target")
    eq(R.List()[1].guid, "Player-1-K", "kos first")
    R.OnPlateRemoved("nameplate10")
    clock = clock + 301
    R.Prune()
    eq(#R.List(), 6, "unseen 5 min drops (the target-only kos and the removed plate); plates still up stay")
    for _, e in ipairs(R.List()) do assert(e.guid ~= "Player-1-K" and e.guid ~= "Player-1-P10", "dropped: " .. e.guid) end
end

function T.test_removed_uses_token_not_game_reads()
    local R = setup()
    enemy("nameplate1", "A"); R.OnSighting("nameplate1", "nameplate1")
    _G.UnitGUID = function() error("must not read at removal") end
    R.OnPlateRemoved("nameplate1")
    eq(R.List()[1].inRange, false)
end

function T.test_kos_alert_once_and_quiet()
    local R = setup()
    enemy("target", "A"); R.OnSighting("target"); R.AddKos("target")
    R.Forget()
    local before = #lines
    R.OnSighting("target"); eq(#lines, before + 1, "kos chat line")
    R.OnSighting("target"); eq(#lines, before + 1, "no re-alert")
    eq(sounds, 0, "no sound unless asked")
end

function T.test_kos_bounded_and_no_targets_you()
    local R = setup()
    for i = 1, R.KOS_MAX + 5 do enemy("target", "N" .. i); R.AddKos("target") end
    local n = 0; for _ in pairs(_G.TorporSimDB.kos) do n = n + 1 end
    eq(n, R.KOS_MAX)
    eq(R.TargetsYou, nil, "the targets-you warning is dropped")
end

function T.test_john_tools_no_guid()
    local R, ns = setup()
    enemy("target", "A"); R.OnSighting("target"); R.AddKos("target")
    local r = ns.Tools.reg["radar.nearby"].run({})
    eq(r.n, 1); eq(r.list[1].label, "Non-guild Rogue"); eq(r.list[1].kos, true)
    assert(r.list[1].guid == nil)
    eq(ns.Tools.reg["radar.nearby"].kind, "read")
    eq(ns.Tools.reg["radar.kos_mark"].kind, "action")
    eq(ns.Tools.reg["radar.kos_count"].run({}).n, 1)
    ns.Tools.reg["radar.kos_clear"].run({})
    eq(ns.Tools.reg["radar.kos_count"].run({}).n, 0)
end

function T.test_plate_then_target_stays_in_range()
    local R = setup()
    enemy("nameplate1", "A"); R.OnSighting("nameplate1", "nameplate1")
    enemy("target", "A"); R.OnSighting("target")
    eq(R.List()[1].inRange, true, "a target sighting does not clear the plate")
    R.OnPlateRemoved("nameplate1")
    eq(R.List()[1].inRange, false)
end

function T.test_clear_kos_without_db_and_foreign_entries()
    local R = setup()
    _G.TorporSimDB = nil
    R.ClearKos()
    eq(R.KosCount(), 0)
    _G.TorporSimDB = { kos = { junk = true } }
    for i = 1, R.KOS_MAX + 2 do enemy("target", "Z" .. i); assert(R.AddKos("target")) end
    local n = 0; for _ in pairs(_G.TorporSimDB.kos) do n = n + 1 end
    assert(n <= R.KOS_MAX, "bounded even with a junk entry: " .. n)
end

function T.test_tag_refresh_on_removed_add_clear()
    local R = setup()
    local shown = {}
    local plate = {}
    _G.C_NamePlate = { GetNamePlateForUnit = function() return plate end }
    _G.CreateFrame = function()
        local f = { Show = function(s) shown[s] = true end, Hide = function(s) shown[s] = false end, SetSize = function() end, SetPoint = function() end }
        f.CreateFontString = function() return { SetPoint = function() end, SetTextColor = function() end, SetText = function() end } end
        return f
    end
    enemy("nameplate1", "A"); R.OnSighting("nameplate1", "nameplate1"); R.AddKos("nameplate1")
    R.RefreshTags()
    local f; for k, v in pairs(shown) do f = k; eq(v, true, "tag shown") end
    assert(f)
    R.OnEvent("NAME_PLATE_UNIT_REMOVED", "nameplate1"); eq(shown[f], false, "hidden when the plate goes")
    R.OnSighting("nameplate1", "nameplate1"); R.RefreshTags(); eq(shown[f], true)
    R.ClearKos(); eq(shown[f], false, "cleared with the list")
    _G.CreateFrame = nil
end

return T
