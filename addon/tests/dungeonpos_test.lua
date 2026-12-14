-- 4.21 P3B.1: the 4-tier in-dungeon position solver (master prompt PHASE 3B.1). Positions.DungeonOpen/Step/Reanchor:
-- tier 1 direct map pos, tier 2 portal-anchor dead reckoning clamped to the WMO corridor grid with stair floor switches,
-- tier 3 zero-drift re-anchors on a known boss/rare/quest NPC or a named subzone room. Behaviour only, no frames.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, w) assert(math.abs(a - b) < 1e-9, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    local ns = F.setup()
    assert(loadfile(F.Mock.addon_dir .. "/Positions.lua"))("TorporSim", ns)
    return ns, ns.Positions
end

-- a two-floor dungeon: one corridor per floor, a stair mouth linking them, two known bosses
local FLOORS = {
    f = { { n = "The Halls", u = 310 }, { n = "The Vault", u = 311 } },
    entrance = { floor = 1, x = 0.5, y = 0.5 },
    span = { [1] = { w = 100, h = 100 }, [2] = { w = 80, h = 80 } },
    walk = { [1] = { { 0.3, 0.3, 0.7, 0.7 } }, [2] = { { 0.1, 0.7, 0.5, 0.9 } } },
    stairs = { { floor = 1, x = 0.65, y = 0.5, r = 0.05, to = 2, tx = 0.2, ty = 0.8 } },
    rooms = { ["The Vault"] = { floor = 2, x = 0.3, y = 0.8 } },
    known = { ["Baron Silverlaine"] = { floor = 2, x = 0.3044, y = 0.774 }, ["Commander Springvale"] = { floor = 1, x = 0.2804, y = 0.5973 } },
    p = { { "Baron Silverlaine", 2, 0.3044, 0.774 } },
}

function T.test_open_anchors_at_the_entrance_and_closes()
    local _, P = setup()
    local s = P.DungeonOpen("Shadowfang Keep", FLOORS)
    eq(s.x, 0.5); eq(s.y, 0.5); eq(s.floor, 1); eq(s.exact, false)
    eq(P.DungeonState(), s)
    P.DungeonClose()
    eq(P.DungeonState(), nil)
    eq(P.DungeonStep(nil, 1), nil, "no step without a run")
end

function T.test_tier1_direct_map_pos_wins_and_is_exact()
    local _, P = setup()
    P.DungeonOpen("Shadowfang Keep", FLOORS)
    local api = { mapPos = function(ui) eq(ui, 310); return 0.42, 0.61 end }
    local s = P.DungeonStep(api, 10)
    eq(s.tier, 1); eq(s.exact, true); eq(s.x, 0.42); eq(s.y, 0.61)
    -- a secret or off-map value is not a position: it falls through to dead reckoning
    local api2 = { mapPos = function() return 1.4, -0.2 end }
    s = P.DungeonStep(api2, 10.1)
    eq(s.tier, 2); eq(s.exact, false)
    local api3 = { mapPos = function() return nil end }
    s = P.DungeonStep(api3, 10.2)
    eq(s.tier, 2)
end

function T.test_tier2_dead_reckoning_follows_yaw_speed_and_clamps_to_the_corridor()
    local _, P = setup()
    P.DungeonOpen("Shadowfang Keep", FLOORS)
    local api = { facing = function() return math.pi / 2 end, speed = function() return 7 end }
    local s = P.DungeonStep(api, 0)          -- first step only anchors the clock
    eq(s.x, 0.5)
    s = P.DungeonStep(api, 1)                -- one second east at 7 yd/s on a 100 yd floor
    near(s.x, 0.57); near(s.y, 0.5)
    eq(s.tier, 2); eq(s.exact, false)
    -- the corridor rect on floor 1 stops at x = 0.7: keep walking east and the snap holds the line
    s = P.DungeonStep(api, 3)
    near(s.x, 0.7, "clamped onto the corridor"); eq(s.floor, 1)
    -- north (yaw 0) is up: y goes down the map
    local apiN = { facing = function() return 0 end, speed = function() return 10 end }
    s = P.DungeonStep(apiN, 4)
    near(s.y, 0.4, "north is up the map"); eq(s.floor, 1)
end

function T.test_stairs_switch_floor_at_the_mouth()
    local _, P = setup()
    P.DungeonOpen("Shadowfang Keep", FLOORS)
    local api = { facing = function() return math.pi / 2 end, speed = function() return 7 end }
    P.DungeonStep(api, 0)
    local s = P.DungeonStep(api, 2)          -- east into the stair mouth at (0.65, 0.5)
    eq(s.floor, 2, "the stair carries you down")
    near(s.x, 0.2); near(s.y, 0.8); eq(s.exact, false)
    eq(P.DungeonStep({ mapPos = function(ui) if ui == 311 then return 0.25, 0.75 end end }, 3).tier, 1)
end

function T.test_zero_drift_reanchors_on_known_npcs_and_named_rooms()
    local _, P = setup()
    P.DungeonOpen("Shadowfang Keep", FLOORS)
    local api = { facing = function() return math.pi / 2 end, speed = function() return 7 end }
    P.DungeonStep(api, 0); P.DungeonStep(api, 1)
    eq(P.DungeonReanchor("Nobody", nil), nil, "an unknown name changes nothing")
    local s = P.DungeonReanchor("Baron Silverlaine", nil)
    eq(s.floor, 2); near(s.x, 0.3044); near(s.y, 0.774); eq(s.exact, true); eq(s.tier, 3)
    s = P.DungeonReanchor("The Vault", nil)
    eq(s.floor, 2); near(s.x, 0.3); eq(s.exact, true)
    eq(P.DungeonReanchor("Baron Silverlaine", nil) ~= nil and P.DungeonState().tier, 3)
    P.DungeonClose()
    eq(P.DungeonReanchor("Baron Silverlaine", nil), nil)
end

function T.test_secret_map_pos_is_scrubbed_not_compared()
    -- Midnight-style secret values can be number-typed and raise on comparison: the map pos must be
    -- scrubbed with issecretvalue before any compare or range check, or DungeonStep errors in combat.
    -- 4.22.1 audit finding.
    local _, P = setup()
    P.DungeonOpen("Shadowfang Keep", FLOORS)
    local seen = 0
    local real = _G.issecretvalue
    _G.issecretvalue = function(v) seen = seen + 1; return rawequal(v, F.Mock.SECRET) end
    local ok, s = pcall(P.DungeonStep, { mapPos = function() return F.Mock.SECRET, 0.6 end }, 10)
    assert(ok, "a secret map pos must not error: " .. tostring(s))
    local stier, sexact = s.tier, s.exact -- capture now: the state table is shared and the next step mutates it
    local plain = pcall(P.DungeonStep, { mapPos = function() return 0.42, 0.61 end }, 10.5)
    _G.issecretvalue = real
    assert(seen > 0, "the map pos is scrubbed with issecretvalue before comparison (checked " .. seen .. " times)")
    assert(plain and stier == 2 and sexact == false, "the secret pos falls through to dead reckoning")
    local st = P.DungeonState()
    assert(st.tier == 1 and st.exact == true and st.x == 0.42 and st.y == 0.61, "a plain pos still wins")
end

return F.wrap(T)