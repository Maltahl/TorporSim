-- F247 bag rank marks + gear-set marks (Overlay.lua): plan rank "#N", levelling upgrade "%" text, off-spec-only upgrades in a
-- second colour, a gear-set icon on pieces of any saved set (off-spec and backup sets too); gear-set pieces are always kept by
-- Sell/Butler/auto-sell; John tools bags.marks / gear.set_of.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- pure: env stubs, no game
local function env(o)
    o = o or {}
    return {
        wanted = function(id) return (o.wanted or {})[id] end,
        delta = function(id) return (o.delta or {})[id] end,
        gain = function(id) return (o.gain or {})[id] end,
        pct = function(g) return g and g * 2 or nil end,
        off = function(_, id) return (o.off or {})[id] end,
        setOf = function(id) return (o.sets or {})[id] end,
    }
end

function T.test_plan_item_shows_its_rank()
    local O = Mock.load("Overlay").Overlay
    local m = O.BagMark(10, "item:10", env({ wanted = { [10] = { rank = 2 } }, delta = { [10] = 5 } }))
    eq(m.text, "#2", "plan rank"); eq(m.off, nil, "main spec colour")
    assert(m.tint[2] == 1, "green tint")
end

function T.test_levelling_upgrade_shows_percent()
    local O = Mock.load("Overlay").Overlay
    eq(O.BagMark(11, "item:11", env({ gain = { [11] = 1.6 } })).text, "+3.2%", "small % keeps a decimal")
    eq(O.BagMark(11, "item:11", env({ gain = { [11] = 6 } })).text, "+12%", "10% and up: whole number")
    -- a plan item that is no upgrade now falls through to the levelling gain
    eq(O.BagMark(12, "item:12", env({ wanted = { [12] = { rank = 1 } }, delta = { [12] = 0 } })), nil, "no gain, no set: no mark")
end

function T.test_offspec_only_upgrade_in_second_colour()
    local O = Mock.load("Overlay").Overlay
    local m = O.BagMark(13, "item:13", env({ off = { [13] = { spec = "Restoration", pct = 4.04 } } }))
    eq(m.text, "+4.0%"); eq(m.off, true, "off-spec flag")
    assert(m.tint[3] == 1 and m.tint[1] < 0.5, "blue-ish tint")
    eq(O.BagMark(13, "item:13", env({ off = { [13] = { spec = "Restoration", pct = 0.2 } } })), nil, "under MIN_PCT: no mark")
    -- main spec beats off spec
    eq(O.BagMark(14, "item:14", env({ gain = { [14] = 1 }, off = { [14] = { pct = 9 } } })).off, nil, "main wins")
end

function T.test_gear_set_piece_gets_the_set_mark()
    local O = Mock.load("Overlay").Overlay
    local m = O.BagMark(15, "item:15", env({ sets = { [15] = "Resto set 1" } }))
    eq(m.set, "Resto set 1"); eq(m.text, nil, "no upgrade text"); eq(m.tint, nil, "no tint")
    local u = O.BagMark(15, "item:15", env({ sets = { [15] = "Resto set 1" }, gain = { [15] = 1 } }))
    eq(u.set, "Resto set 1"); eq(u.text, "+2.0%", "set + upgrade both")
end

function T.test_gearsets_setof_any_spec()
    Mock.reset()
    _G.TorporSimCharDB = { gearSets = { { name = "Enh set 1", spec = "Enhancement", items = { [16] = 500 } },
        { name = "Backup weapons", spec = "Enhancement", items = { [16] = 501, [17] = 502 } },
        { name = "Resto set 1", spec = "Restoration", items = { [5] = 600 } } } }
    local G = Mock.load("GearSets").GearSets
    eq(G.SetOf(500), "Enh set 1"); eq(G.SetOf(502), "Backup weapons"); eq(G.SetOf(600), "Resto set 1", "off-spec set")
    eq(G.SetOf(999), nil); eq(G.SetOf(nil), nil)
end

local function sellNs(sets)
    Mock.reset()
    _G.TorporSimCharDB = { gearSets = sets }
    return Mock.load("Sell", "GearSets")
end

function T.test_gear_set_piece_is_always_kept_by_sell()
    local ns = sellNs({ { name = "Resto set 1", spec = "Restoration", items = { [5] = 600 } } })
    local S = ns.Sell
    local kind, why = S.Classify({ id = 600 }, { class = "shaman" })
    eq(kind, "kept", "gear-set piece"); assert(why:find("Resto set 1", 1, true), why)
    eq(S.Classify({ id = 601 }, { class = "shaman" }), nil, "not in a set")
    eq(S.Classify({ id = 600, bound = true }, {}), "hide", "soulbound stays hidden from the sell list")
end

function T.test_auto_sell_never_sells_a_gear_set_piece()
    local ns = sellNs({ { name = "Backup weapons", spec = "Enhancement", items = { [16] = 700 } } })
    local q = ns.Sell.AutoQueue({ { id = 700, grey = true, bag = 0, slot = 1 }, { id = 701, grey = true, bag = 0, slot = 2 } }, { class = "shaman" })
    eq(#q, 1, "one sold"); eq(q[1].id, 701, "the grey not in a set")
end

function T.test_john_tools_registered()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimCharDB = { gearSets = { { name = "Resto set 1", spec = "Restoration", items = { [5] = 600 } } } }
    local ns = Mock.load("Json", "Settings", "Overlay", "Tools", "GearSets")
    ns.Overlay.RegisterTools()
    ns.Overlay.RegisterTools() -- twice (each PLAYER_LOGIN): no error
    local r = ns.Tools.Call("gear.set_of", { item = 600 })
    assert(r.ok and r.r.set == "Resto set 1", tostring(r.err))
    r = ns.Tools.Call("gear.set_of", { item = 1 })
    assert(r.ok and r.r.set == nil, tostring(r.err))
    Mock.with_bags({ "|Hitem:600::|h[x]|h", "|Hitem:2::|h[y]|h" })
    r = ns.Tools.Call("bags.marks", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.n, 1, "one marked item"); eq(r.r.items[1].i, 600); eq(r.r.items[1].set, "Resto set 1")
    eq(ns.Tools.reg["bags.marks"].kind, "read"); eq(ns.Tools.reg["gear.set_of"].kind, "read")
end

-- the live env: Rolls.OffSpec against a Restoration set, the gear set by GearSets (same fixture as rolls_test)
function T.test_live_env_offspec_and_set()
    Mock.reset()
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats, _G.hooksecurefunc = nil, nil, nil, nil, nil
    _G.UnitLevel = function() return 20 end
    _G.GetInventoryItemLink = function(_, slot)
        local id = ({ [10] = 100, [5] = 110 })[slot]
        return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h")
    end
    _G.TorporSimDB = { plan = { pawn = '( Pawn: v1: "x": Class=shaman, Agility=1 )', meta = { spec = "Enhancement" }, set = {}, top = {}, drops = {} } }
    _G.TorporSimCharDB = { gearSets = { { name = "Resto set 1", spec = "Restoration", items = { [10] = 100, [5] = 110 } } } }
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export", "Settings", "Wanted" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = { "100;hands;10;leather;;agi=5,int=2;Quest: Old Gloves", "110;chest;10;leather;;agi=500,int=20;Quest: Big Chest",
        "103;hands;10;leather;;int=30;Drop: C", "104;hands;30;leather;;int=60;Drop: D", "105;hands;10;mail;;int=60;Drop: E" }
    for _, f in ipairs({ "Level", "BiS", "History", "Planner", "GearSets", "Rolls", "Overlay" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    _G.TorporSim = ns
    local m = ns.Overlay.BagMark(103, "|Hitem:103:0:0:0:0:0:0:0:60|h[C]|h")
    assert(m and m.off and m.text:find("%%$"), "off-spec mark: " .. tostring(m and m.text))
    local s = ns.Overlay.BagMark(110, "|Hitem:110:0:0:0:0:0:0:0:60|h[B]|h")
    eq(s and s.set, "Resto set 1", "worn set piece gets the set mark")
    -- off-spec marks follow the main mark's wear rule: no level 30 item at 20, no mail before 40
    eq(ns.Overlay.BagMark(104, "|Hitem:104:0:0:0:0:0:0:0:60|h[D]|h"), nil, "too high level: no off-spec mark")
    eq(ns.Overlay.BagMark(105, "|Hitem:105:0:0:0:0:0:0:0:60|h[E]|h"), nil, "mail at 20: no off-spec mark")
end

return T
