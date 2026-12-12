-- Gather.lua (4.20 F077): gathering journal (counts, yields, new-node toast, zone runs), skill tint from the farm data, respawn learned
-- from own revisits, soft-interact sparkle CVars (out of combat, prior values saved and restored). Pure rules, no client.
local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local cvars, combat, clock, toasts, pos
local function load(withData)
    _G.TorporSim = nil; _G.TorporSimDB = nil
    cvars, combat, clock, toasts, pos = { SoftTargetInteract = "1", SoftTargetIconGameObject = "0" }, false, 1000, {}, { 0.5, 0.5 }
    _G.InCombatLockdown = function() return combat end
    _G.GetTime = function() return clock end
    _G.time = function() return clock end
    _G.GetCVar = function(k) return cvars[k] end
    _G.SetCVar = function(k, v) if combat then error("blocked in combat") end cvars[k] = tostring(v) end
    _G.GetRealZoneText = function() return "Elwynn Forest" end
    _G.print = function(s) toasts[#toasts + 1] = s end
    local ns = { Governor = { Toast = function(fn) fn(); return true end } }
    if withData then
        ns.GD = { Data = function() return { farms = { rows = {
            { "o", "Copper Vein", "Elwynn Forest", 1, 1, 120, {}, "" },
            { "h", "Peacebloom", "Elwynn Forest", 1, 1, 120, {}, "" },
        } } } end }
        ns.Farms = { Data = function() return ns.GD.Data().farms end }
    end
    _G.TorporSim = ns
    assert(loadfile(dir .. "/../TorporSim/Gather.lua"))("TorporSim", ns)
    ns.Gather.Pos = function() return pos[1], pos[2] end
    return ns.Gather, ns
end
local function loot(G, obj, items, name)
    return G.OnLoot({ guid = "GameObject-0-1-0-0-" .. obj .. "-00001", name = name, zone = "Elwynn Forest" }, items or { { id = 2770, qty = 2 } })
end

function T.test_tint_by_skill()
    local G = load()
    eq(G.Tint(10, 50), "red"); eq(G.Tint(50, 50), "orange"); eq(G.Tint(75, 50), "yellow"); eq(G.Tint(100, 50), "green"); eq(G.Tint(150, 50), "grey")
    eq(G.Tint(nil, 50), nil); eq(G.Tint(50, nil), nil)
end

function T.test_skill_of_from_farm_data_only()
    local G = load(true)
    eq(G.SkillOf("Copper Vein"), 1); eq(G.KindOf("Peacebloom"), "herb"); eq(G.KindOf("Copper Vein"), "ore")
    eq(G.SkillOf("Unknown Thing"), nil)
    local G2 = load(false)
    eq(G2.SkillOf("Copper Vein"), nil, "no data, no tint")
end

function T.test_journal_counts_yields_and_toast()
    local G = load(true)
    assert(loot(G, 1731, nil, "Copper Vein"), "counted")
    eq(#toasts, 1, "new node toast"); assert(toasts[1]:find("Copper Vein"))
    clock = clock + 100
    G.OnLoot({ guid = "GameObject-0-1-0-0-1731-00002", name = "Copper Vein", zone = "Elwynn Forest" }, { { id = 2770, qty = 3 } })
    eq(#toasts, 1, "no second toast")
    local n = G.Node(1731); eq(n.count, 2); eq(n.items[2770], 5); eq(n.kind, "ore")
end

function T.test_same_loot_window_counts_once_and_creatures_ignored()
    local G = load(true)
    loot(G, 5, nil, "Peacebloom"); loot(G, 5, nil, "Peacebloom")
    eq(G.Node(5).count, 1)
    eq(G.OnLoot({ guid = "Creature-0-1-0-0-99-0001" }, { { id = 1, qty = 1 } }), false)
    eq(G.OnLoot({ guid = 5 }, {}), false)
end

function T.test_runs_and_zone_loops()
    local G = load(true)
    loot(G, 1, nil, "Copper Vein"); clock = clock + 60
    G.OnLoot({ guid = "GameObject-0-1-0-0-2-1", name = "Peacebloom", zone = "Elwynn Forest" }, { { id = 2447, qty = 1 } })
    local r = G.Runs()[1]; eq(r.n, 2); eq(r.zone, "Elwynn Forest")
    clock = clock + G.RUN_GAP + 1
    G.OnLoot({ guid = "GameObject-0-1-0-0-2-2", name = "Peacebloom", zone = "Elwynn Forest" }, { { id = 2447, qty = 1 } })
    eq(#G.Runs(), 2, "gap starts a new run")
    local z = G.Zone("Elwynn Forest"); eq(z.runs, 2); eq(z.nodes, 3)
end

function T.test_respawn_after_three_revisits()
    local G = load(true)
    for i = 1, 4 do
        G.OnLoot({ guid = "GameObject-0-1-0-0-1731-" .. i, name = "Copper Vein", zone = "Elwynn Forest" }, {})
        if i < 4 then clock = clock + 600 end
        if i == 3 then eq(G.Respawn("Elwynn Forest", 1731), nil, "only 2 revisits") end
    end
    eq(G.Respawn("Elwynn Forest", 1731), 10, "3 revisits 10 min apart")
    assert(G.BackIn("Elwynn Forest", 1731):find("about 10 min"))
end

function T.test_journal_is_bounded()
    local G = load(true)
    for i = 1, G.MAX_NODES + 40 do clock = clock + 1; G.OnLoot({ guid = "GameObject-0-1-0-0-" .. i .. "-1", name = "N" .. i, zone = "Z" .. (i % 80) }, { { id = i, qty = 1 } }) end
    local c = 0; for _ in pairs(_G.TorporSimDB.gather.nodes) do c = c + 1 end
    assert(c <= G.MAX_NODES, c)
    assert(#G.Runs() <= G.MAX_RUNS)
end

function T.test_sparkle_saves_and_restores_cvars()
    local G = load()
    eq(G.SetSparkle(true), true)
    eq(cvars.SoftTargetInteract, "3"); eq(cvars.SoftTargetIconGameObject, "1")
    G.SetSparkle(true) -- again: prior values must not be overwritten with ours
    eq(G.SetSparkle(false), true)
    eq(cvars.SoftTargetInteract, "1"); eq(cvars.SoftTargetIconGameObject, "0")
end

function T.test_sparkle_waits_for_combat()
    local G = load()
    combat = true
    eq(G.SetSparkle(true), false, "queued")
    eq(cvars.SoftTargetInteract, "1")
    combat = false
    G.OnRegenEnabled()
    eq(cvars.SoftTargetInteract, "3")
end

function T.test_tools_registered()
    local ns0 = {}
    _G.TorporSim = nil
    local G, ns = load(true)
    -- tools register only when Tools is present at load: reload with it
    _G.TorporSim = nil
    local reg = {}
    local ns2 = { Governor = ns.Governor, Tools = { Register = function(n, d) reg[n] = d; return true end, reg = reg } }
    assert(loadfile(dir .. "/../TorporSim/Gather.lua"))("TorporSim", ns2)
    assert(reg["gather.summary"] and reg["gather.summary"].kind == "read")
    assert(reg["gather.sparkle"] and reg["gather.sparkle"].kind == "action")
    local r = reg["gather.summary"].run({})
    eq(type(r), "table")
end

function T.test_secret_softinteract_guid_not_compared()
    local G, ns = load(true)
    local g = "GameObject-0-1-0-0-1731-00009"
    ns.Farms.ReadLoot = function() return { { id = 2770, qty = 1, sources = { { guid = g, qty = 1 } } } } end
    local armed = false
    _G.UnitGUID = function() armed = true; return g end
    _G.UnitName = function() return "Copper Vein" end
    _G.issecretvalue = function(v) if armed and v == g then armed = false; return true end return false end
    local ok = pcall(G.OnLootReady)
    _G.issecretvalue = nil
    assert(ok)
    eq(G.Node(1731).name, nil, "secret guid: name not taken from softinteract")
end

function T.test_player_skill_with_only_second_profession()
    local G = load(true)
    _G.GetProfessions = function() return nil, 5 end
    _G.GetProfessionInfo = function(i) if i == 5 then return "Herbalism", 0, 120, 300, 0, 0, 0, 5 end end
    local ok, v = pcall(G.PlayerSkill, "herb")
    _G.GetProfessions, _G.GetProfessionInfo = nil, nil
    assert(ok); eq(v, 125)
end

return T
