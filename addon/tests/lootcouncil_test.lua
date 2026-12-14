-- The guild loot council in game (Rolls.lua, 4.21 P5.3d): the signed sync update of kind "loot" carries the officers' awards
-- (which the yearbook already shows) and the tank priority set; R.TankPrio reads it and R.TipLines marks council items.
-- Pure data: the update is faked through the comm fixture, no network.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function send(ns, payload)
    local frames = assert(ns.Codec.Frames("U", ns.Codec.NewId(), payload))
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
end

-- the server's shape: awards newest first (at unix seconds), prio a flat item-id list
local function loot()
    return {
        awards = {
            { itemId = 19019, character = "Torpor", note = "main spec", at = 1797249600 },
            { itemId = 19020, character = "Bobby", note = nil, at = 1797163200 } },
        prio = { 19019, 22695 } }
end

local function rolls(ns)
    return F.Mock.load("Json", "Settings", "Updates", "Wanted", "Tools", "Level", "BiS", "History", "Planner", "GearSets", "Rolls").Rolls
end

function T.test_loot_update_is_accepted_and_stored()
    local ns = F.setup()
    eq(ns.Updates.Get("loot"), nil, "nothing before any update")
    send(ns, F.signed({ v = 1, id = "l1", ts = F.NOW - 5, kind = "loot", d = loot() }))
    local u = ns.Updates.Get("loot")
    assert(u and u.d and type(u.d.prio) == "table" and #u.d.prio == 2, "the loot update is stored under its kind")
    assert(u.d.awards and #u.d.awards == 2, "the awards travel too")
end

function T.test_tank_prio_reads_the_synced_set()
    local ns = F.setup()
    local R = rolls(ns)
    eq(R.TankPrio(19019), nil, "no update, no opinion")
    send(ns, F.signed({ v = 1, id = "l1", ts = F.NOW - 5, kind = "loot", d = loot() }))
    eq(R.TankPrio(19019), true, "a council tank item")
    eq(R.TankPrio(22695), true, "the second council item")
    eq(R.TankPrio(99999), false, "an item the council did not mark")
    eq(R.TankPrio(nil), nil, "no item, no opinion")
end

function T.test_tip_lines_mark_council_items()
    local ns = F.setup()
    local R = rolls(ns)
    send(ns, F.signed({ v = 1, id = "l1", ts = F.NOW - 5, kind = "loot", d = loot() }))
    local lines = R.TipLines({ id = 19019 })
    local found = false
    for _, l in ipairs(lines) do if l:find("council", 1, true) then found = true end end
    assert(found, "the council line shows on a tank priority item: " .. table.concat(lines, " | "))
    local other = R.TipLines({ id = 42 })
    for _, l in ipairs(other) do assert(not l:find("council", 1, true), "no council line on an unmarked item") end
end

return T