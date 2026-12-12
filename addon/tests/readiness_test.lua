-- Readiness.lua (F060): your own raid readiness score (same maths as site/guild/readiness.js) and the John tool raid.readiness.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup(o)
    o = o or {}
    Mock.reset({ name = "Me" })
    _G.UnitLevel = function() return o.level or 60 end
    _G.InCombatLockdown = function() return false end
    _G.GetAverageItemLevel = function() return o.ilvl or 60, o.ilvl or 60 end
    local ns = Mock.load("Json", "Settings", "Tools", "Readiness")
    ns.CollectGear = function() local t = {}; for i = 1, o.worn or 17 do t[i] = { id = i, enchant = i <= (o.ench or 11) and 100 + i or nil } end; return t end
    ns.Attune = { Export = function() return o.attune end }
    return ns.Readiness, ns
end
local ONY = { onyxia = { done = true, step = 16, of = 16 } }

function T.test_raids_never_list_excluded_raids()
    local R = setup()
    local ids = {}
    for _, r in ipairs(R.RAIDS) do ids[#ids + 1] = r.id end
    assert(table.concat(ids, ",") == "onyxia,ubrs", table.concat(ids, ","))
    for _, bad in ipairs({ "mc", "bwl", "zg", "aq20", "aq40" }) do assert(R.Score({ level = 60 }, bad) == nil, bad) end
end

function T.test_enchant_count_is_marked_unconfirmed()
    local R = setup()
    assert(R.ENCHANT_SLOTS.unconfirmed == true and R.ENCHANT_SLOTS.count == 11)
end

function T.test_full_set_scores_100()
    local R = setup()
    local s = R.Score({ level = 60, ilvl = 60, gear = { worn = 17, enchanted = 11 }, attune = ONY }, "onyxia")
    assert(s.score == 100, tostring(s.score))
end

function T.test_gaps_and_gate_and_unknown()
    local R = setup()
    local s = R.Score({ level = 60, ilvl = 30, gear = { worn = 17, enchanted = 0 }, attune = { onyxia = { done = false, step = 4, of = 16 } } }, "onyxia")
    assert(s.score > 0 and s.score < 60, tostring(s.score))
    assert(#s.gaps == 3, #s.gaps)
    assert(R.Score({ level = 45, ilvl = 60, gear = { worn = 17, enchanted = 11 }, attune = ONY }, "onyxia").score == 0, "level gate")
    local u = R.Score({ level = 60 }, "onyxia")
    assert(u.score == 0 and not u.known.attune and not u.known.enchants and not u.known.gear)
end

function T.test_line_is_formatted_with_whole_numbers()
    local R = setup()
    local s = R.Score({ level = 60, ilvl = 59, gear = { worn = 17, enchanted = 10 }, attune = { ubrs = { done = true, step = 2, of = 2 } } }, "ubrs")
    assert(s.score == 97 and s.line == "Upper Blackrock Spire 97/100", tostring(s.line))
end

function T.test_own_reads_character()
    local R = setup({ ench = 5, attune = ONY, ilvl = 58 })
    local m = R.Own()
    assert(m.level == 60 and m.gear.enchanted == 5 and m.gear.worn == 17 and m.attune.onyxia.done and m.ilvl == 58)
end

function T.test_tool_registered_read_only_with_enum_arg()
    local _, ns = setup({ attune = ONY })
    local d = ns.Tools.reg["raid.readiness"]
    assert(d and d.kind == "read" and d.args.raid.type == "enum")
    local r = ns.Tools.Call("raid.readiness", { raid = "onyxia" })
    assert(r.ok and r.r.score and r.r.unconfirmed_enchant_count == true, tostring(r.err))
    assert(not ns.Tools.Call("raid.readiness", { raid = "mc" }).ok, "excluded raid refused by the schema")
    assert(not ns.Tools.Call("raid.readiness", { raid = "bwl" }).ok)
end
return T
