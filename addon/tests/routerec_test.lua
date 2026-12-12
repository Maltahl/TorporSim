-- F422 addon side (RouteRec.lua): opt-in guild dungeon route recorder. Consent "routes" (off), instance only, floor + subzone (position
-- only where the client gives one), boss kill order + time, floor-change points, interactable clicks, rares not seen, bounded storage,
-- de-personalised upload payload (guild confirmed + consent), excluded raids never, John tool read-only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock, floor, sub, pos, inst, guild
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB = {}
    clock, floor, sub, pos, guild = 1000, 100, "Entrance", nil, (o.guild ~= false)
    inst = o.inst or { name = "Blackmaw Hold", id = 9001, type = "party" }
    _G.time = function() return clock end
    _G.IsInInstance = function() return inst ~= nil, inst and inst.type or "none" end
    _G.GetInstanceInfo = function() if inst then return inst.name, inst.type, 0, "", 5, 0, false, inst.id end return "Stormwind City", "none", 0, "", 0, 0, false, 0 end
    _G.GetSubZoneText = function() return sub end
    _G.IsInGuild = function() return guild end
    _G.GetGuildInfo = function() if guild then return "Torpor" end end
    _G.C_Map = { GetBestMapForUnit = function() return floor end,
        GetPlayerMapPosition = function() if pos then return { GetXY = function() return pos[1], pos[2] end } end end }
    local ns = Mock.load("Json", "Settings", "Tools", "Wanted", "Consent", "Rares", "RouteRec")
    if o.consent ~= false then ns.Consent.Set("routes", true) end
    return ns.RouteRec, ns
end

function T.test_off_by_default_records_nothing()
    local R, ns = setup({ consent = false })
    eq(ns.Consent.Get("routes"), false)
    assert(ns.Consent.TEXT.routes:find("Off by default"))
    R.Sample(); R.OnEvent("ENCOUNTER_END", 1, "Boss", 0, 5, 1)
    eq(#R.Runs(), 0)
end

function T.test_floor_subzone_boss_order_and_floor_change_point()
    local R = setup()
    pos = { 0.25, 0.5 }
    R.Sample()
    local run = R.Current()
    eq(run.name, "Blackmaw Hold"); eq(#run.floors, 1); eq(run.floors[1].m, 100); eq(run.floors[1].z, "Entrance")
    clock = 1060; pos = { 0.3, 0.6 }; R.Sample()
    clock = 1100; floor = 101; sub = "Upper Hall"; pos = nil; R.Sample()
    eq(#run.floors, 2)
    eq(#run.links, 1); eq(run.links[1].a, 100); eq(run.links[1].b, 101)
    eq(run.links[1].x, 3000, "last position before the floor id changed"); eq(run.links[1].y, 6000)
    clock = 1300; R.OnEvent("ENCOUNTER_END", 5, "Gatekeeper Vorn", 0, 5, 1)
    clock = 1400; R.OnEvent("ENCOUNTER_END", 6, "Wipe Boss", 0, 5, 0) -- a wipe is no kill
    clock = 1500; R.OnEvent("ENCOUNTER_END", 7, "Queen Ashe", 0, 5, 1)
    eq(#run.bosses, 2); eq(run.bosses[1].n, "Gatekeeper Vorn"); eq(run.bosses[1].k, 1); eq(run.bosses[1].t, 300)
    eq(run.bosses[2].k, 2); eq(run.bosses[2].t, 500); eq(run.bosses[2].m, 101); eq(run.bosses[2].x, nil, "no position inside: floor only")
end

function T.test_interactable_clicks_deduped_and_no_players()
    local R = setup()
    pos = { 0.1, 0.2 }; R.Sample()
    R.OnClick("Titan Control Panel"); R.OnClick("Titan Control Panel")
    R.OnClick("Bob-Realm", true) -- a unit (player): never
    eq(#R.Current().clicks, 1); eq(R.Current().clicks[1].n, "Titan Control Panel"); eq(R.Current().clicks[1].x, 1000)
end

function T.test_rare_not_seen_this_lockout()
    local R, ns = setup()
    ns.Rares = { Zone = function(z) return z == "Blackmaw Hold" and { { id = 11, n = "Rare A" }, { id = 12, n = "Rare B" } } or {} end }
    R.Sample()
    R.OnSighting("Creature-0-1-2-3-11-00AA", "rare")
    R.OnSighting("Player-1-0000", "rare") -- not a creature
    R.Leave()
    local run = R.Runs()[1]
    eq(run.rares[11], "seen"); eq(run.rares[12], "unseen")
    eq(run.e, 1000)
end

function T.test_bounded_storage()
    local R = setup()
    for i = 1, 40 do
        inst = { name = "Dungeon " .. i, id = 9100 + i, type = "party" }
        clock = clock + 10; R.Sample(); R.Leave()
    end
    eq(#R.Runs(), R.MAX_RUNS)
    local r = R.Runs()[#R.Runs()]
    eq(r.name, "Dungeon 40")
    inst = { name = "Big", id = 9300, type = "party" }; R.Sample()
    for i = 1, 300 do R.OnClick("Thing " .. i) end
    for i = 1, 100 do floor = 200 + i; R.Sample() end
    assert(#R.Current().clicks <= R.MAX_CLICKS and #R.Current().floors <= R.MAX_FLOORS and #R.Current().links <= R.MAX_LINKS)
end

function T.test_excluded_raids_never()
    for _, nm in ipairs({ "Molten Core", "Blackwing Lair", "Zul'Gurub", "Ruins of Ahn'Qiraj", "Temple of Ahn'Qiraj" }) do
        local R = setup({ inst = { name = nm, id = 1, type = "raid" } })
        R.Sample(); R.OnEvent("ENCOUNTER_END", 1, "X", 0, 40, 1)
        eq(R.Current(), nil, nm); eq(#R.Runs(), 0, nm)
    end
    local R = setup({ inst = { name = "Battleground", id = 30, type = "pvp" } })
    R.Sample(); eq(R.Current(), nil, "only dungeons (party)")
end

function T.test_payload_needs_consent_and_guild_and_is_depersonalised()
    local R, ns = setup()
    R.Sample(); R.OnEvent("ENCOUNTER_END", 5, "Gatekeeper Vorn", 0, 5, 1); R.OnClick("Gong")
    clock = clock + 60; R.Leave()
    local p = R.Payload()
    assert(p and p.v == 1 and #p.runs == 1)
    local s = ns.Json.encode(p)
    assert(s:find("Blackmaw Hold") and s:find("Gatekeeper Vorn"))
    assert(not s:find("Torpor") and not s:find("Name") and not s:find("guid"), "no guild or character names: " .. s)
    guild = false
    local q, why = R.Payload(); eq(q, nil); eq(why, "no guild")
    guild = true; ns.Consent.Set("routes", false)
    q, why = R.Payload(); eq(q, nil); eq(why, "no consent")
    R.Stage(); eq(_G.TorporSimDB.routerec.upload, nil, "off: nothing staged for TorporSync")
    ns.Consent.Set("routes", true); R.Stage()
    eq(_G.TorporSimDB.routerec.upload.v, 1)
end

function T.test_john_tool_read_only()
    local R, ns = setup()
    local t = ns.Tools.reg["routes.status"]
    assert(t and t.kind == "read")
    R.Sample()
    local r = t.run({})
    eq(r.on, true); eq(r.recording, "Blackmaw Hold")
    for name in pairs(ns.Tools.reg) do assert(not name:find("^routes%.") or ns.Tools.reg[name].kind == "read") end
end

function T.test_rares_sighting_path_feeds_the_recorder()
    local R, ns = setup()
    R.Sample()
    _G.UnitClassification = function() return "rareelite" end
    _G.UnitGUID = function() return "Creature-0-1-2-3-77-00AA" end
    ns.Rares.OnSighting("target")
    eq(R.Current().rares[77], "seen")
    _G.UnitGUID = function() return "Creature-0-1-2-3-78-00AA" end
    _G.issecretvalue = function(v) return v == "Creature-0-1-2-3-78-00AA" end
    ns.Rares.OnSighting("target")
    eq(R.Current().rares[78], nil, "secret guid dropped")
    _G.issecretvalue = nil
end

function T.test_secret_values_and_errors_do_not_escape()
    local R = setup()
    _G.issecretvalue = function(v) return v == "SECRET" end
    sub = "SECRET"; R.Sample()
    eq(R.Current().floors[1].z, "")
    R.OnEvent("ENCOUNTER_END", 5, "SECRET", 0, 5, 1); eq(#R.Current().bosses, 0)
    R.OnClick("SECRET"); eq(#R.Current().clicks, 0)
    _G.issecretvalue = nil
    _G.GetSubZoneText = function() error("boom") end
    _G.C_Map.GetBestMapForUnit = function() error("boom") end
    assert(pcall(R.Sample))
end

function T.test_consent_revoked_clears_everything_at_once()
    local R, ns = setup()
    R.Sample(); R.OnEvent("ENCOUNTER_END", 5, "Boss", 0, 5, 1); R.Leave(); R.Stage()
    assert(_G.TorporSimDB.routerec.upload)
    R.Sample()
    ns.Consent.Set("routes", false)
    eq(_G.TorporSimDB.routerec.upload, nil); eq(#_G.TorporSimDB.routerec.runs, 0); eq(R.Current(), nil)
end

function T.test_click_names_filtered()
    local R = setup()
    R.Sample()
    R.OnClick("Corpse of Somebody"); R.OnClick("Bob-Realm"); R.OnClick("Gong")
    eq(#R.Current().clicks, 1); eq(R.Current().clicks[1].n, "Gong")
end

function T.test_reload_inside_dungeon_resumes_the_open_run()
    local R = setup()
    R.Sample(); R.OnClick("Gong")
    local db = _G.TorporSimDB
    local ns2 = Mock.load("Json", "Settings", "Tools", "Wanted", "Consent", "RouteRec")
    ns2.RouteRec.Sample()
    eq(#db.routerec.runs, 1, "no second run"); eq(#db.routerec.runs[1].clicks, 1)
end

function T.test_logout_reload_keeps_one_run_and_rares_stay_open()
    local R, ns = setup()
    ns.Rares = { Zone = function() return { { id = 11, n = "A" } } end }
    R.Sample()
    R.OnEvent("PLAYER_LOGOUT"); R.OnEvent("PLAYER_ENTERING_WORLD")
    R.OnSighting("Creature-0-1-2-3-11-00AA", "rare")
    eq(#R.Runs(), 1); eq(R.Current().e, nil); eq(R.Current().rares[11], "seen")
end

function T.test_seen_rares_bounded_and_stage_clears_when_consent_off()
    local R, ns = setup()
    R.Sample()
    for i = 1, R.MAX_RARES + 20 do R.OnSighting("Creature-0-1-2-3-" .. i .. "-00AA", "rare") end
    local n = 0; for _ in pairs(R.Current().rares) do n = n + 1 end
    eq(n, R.MAX_RARES)
    _G.TorporSimDB.routerec.upload = { v = 1 }
    _G.TorporSimDB.comms.consent.routes = false -- revoked while the addon was not running
    R.Stage()
    eq(_G.TorporSimDB.routerec.upload, nil); eq(#_G.TorporSimDB.routerec.runs, 0)
end

function T.test_stale_open_run_is_not_resumed_and_is_incomplete()
    local R = setup()
    R.Sample()
    local old = R.Current()
    local db = _G.TorporSimDB
    local ns2 = Mock.load("Json", "Settings", "Tools", "Wanted", "Consent", "RouteRec")
    clock = clock + R.RESUME + 100 -- a crash, back much later in the same dungeon
    ns2.RouteRec.Sample()
    eq(#db.routerec.runs, 2); assert(old.e and old.inc, "old run closed as incomplete")
    eq(old.e, 1000)
    clock = clock + 60; ns2.RouteRec.Leave()
    local p = ns2.RouteRec.Payload()
    eq(#p.runs, 1, "the incomplete and the zero-length runs are not uploaded")
end

function T.test_open_run_swept_when_back_outside_after_a_crash()
    local R = setup()
    R.Sample()
    local old = R.Current()
    local ns2 = Mock.load("Json", "Settings", "Tools", "Wanted", "Consent", "RouteRec")
    inst = nil; clock = clock + R.RESUME + 100
    ns2.RouteRec.Sample()
    assert(old.e and old.inc)
end

function T.test_unseen_rares_count_existing_entries_against_the_bound()
    local R, ns = setup()
    local list = {}
    for i = 1, 100 do list[i] = { id = 5000 + i, n = "R" .. i } end
    ns.Rares = { Zone = function() return list end }
    R.Sample()
    for i = 1, R.MAX_RARES - 5 do R.OnSighting("Creature-0-1-2-3-" .. i .. "-00AA", "rare") end
    R.Leave()
    local n = 0; for _ in pairs(R.Runs()[1].rares) do n = n + 1 end
    eq(n, R.MAX_RARES)
end
return T
