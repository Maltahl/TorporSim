-- 4.20 F239 (naowh-stat-weights 3/4/6/9/10 + blackthornes-equipment 4): the weights editor. Per-spec defaults (28), storage that keeps only
-- changed values, named profiles, own/Pawn/wowsims import and export, six spell-school weights, weapon-type multipliers, the active
-- profile driving Level.lua, the "all specs" tooltip lines, the Weights page and the John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function link(id) return "|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h" end
local function setup(o)
    o = o or {}
    Mock.reset({ globals = o.globals })
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats = nil, nil, nil, nil
    local stats = o.stats or { 100, 0, 0, 0, 0 }
    _G.UnitStat = function(_, i) return stats[i], stats[i], 0, 0 end
    _G.GetHitModifier = function() return 0 end
    _G.GetCombatRatingBonus = nil
    if o.class then _G.UnitClass = function() return o.class, o.class:upper() end end
    _G.UnitLevel = function() return o.level or 60 end
    _G.GetInventoryItemLink = function(_, slot) local id = (o.gear or {})[slot]; return id and link(id) end
    _G.TorporSimDB = o.db or {}
    _G.TorporSimCharDB = o.char or {}
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = o.data
    assert(loadfile(Mock.addon_dir .. "/Level.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/StatWeights.lua"))("TorporSim", ns)
    _G.TorporSim = ns
    return ns, ns.Level, ns.StatWeights
end
local function near(a, b, eps) assert(a and math.abs(a - b) < (eps or 1e-6), tostring(a) .. " ~= " .. tostring(b)); return true end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end

---------------------------------------------------------------- defaults
function T.test_defaults_28_specs_rules()
    local _, LV, SW = setup()
    local n = 0
    for cls in pairs(LV.Trees) do
        for _, s in ipairs(SW.Specs(cls)) do
            n = n + 1
            local w = SW.Default(s.key)
            assert(next(w), s.key .. " has no weights")
            for k, v in pairs(w) do assert(type(v) == "number" and v >= 0 and v == v and v < 1e6, s.key .. "." .. k .. " = " .. tostring(v)) end
        end
    end
    assert(n == 28, tostring(n)) -- 27 trees + druid Feral Tank
    assert(#SW.AllKeys() == 28)
    assert(SW.Default("druid.feral_tank").dodge and SW.Default("druid.feral").dodge == nil, "bear has survival weights, cat has none")
    assert(SW.Default("warrior.fury").hit > SW.Default("warrior.arms").hit, "Fury hit above Arms hit")
    for _, k in ipairs({ "hunter.beast_mastery", "hunter.marksmanship", "hunter.survival" }) do
        local w = SW.Default(k); assert(w.rap > w.ap, k .. ": ranged attack power over melee")
    end
    assert(SW.PLACEHOLDER == true, "hand-tuned values are marked as placeholders pending sim runs")
    -- a copy: editing it does not touch the table
    local w = SW.Default("warrior.arms"); w.str = 99
    assert(SW.Default("warrior.arms").str ~= 99)
    assert(SW.Default("nonsense.spec") == nil)
end

function T.test_active_profile_drives_level()
    local _, LV, SW = setup({ gear = { [10] = 100 }, data = { "100;hands;10;leather;;str=10;Q" } })
    near(LV.Weights().str, 2) -- Enhancement by the mock's talents: the melee table
    near(LV.Power(), 200)
    assert(SW.Set("shaman.enhancement", "str", 5))
    near(LV.Weights().str, 5, 1e-9)
    near(LV.Power(), 500)
    local _, label = LV.Weights()
    assert(label:find("My weights", 1, true), label) -- the label names the profile
    assert(SW.UseProfile("shaman.enhancement", "default"))
    near(LV.Weights().str, 2)
    -- a profile beats an imported plan's weights; default hands the job back to the plan
    _G.TorporSimDB.plan = { pawn = '( Pawn: v1: "x": Class=shaman, Strength=7 )' }
    LV.Invalidate()
    near(LV.Weights().str, 7)
    SW.Set("shaman.enhancement", "str", 3)
    near(LV.Weights().str, 3)
end

function T.test_cache_invalidated_on_change()
    local ns, LV, SW = setup({ gear = { [10] = 100 }, data = { "100;hands;10;leather;;str=10;Q" } })
    ns.frame = {} -- weights, gear and power are cached while the window exists
    near(LV.Weights().str, 2); near(LV.Power(), 200)
    SW.Set("shaman.enhancement", "str", 4)
    near(LV.Weights().str, 4); near(LV.Power(), 400)
    SW.UseProfile("shaman.enhancement", "default")
    near(LV.Weights().str, 2); near(LV.Power(), 200)
end

function T.test_spec_weights_follow_profile_of_that_spec()
    local _, LV, SW = setup()
    near(LV.SpecWeights("Restoration").healing, SW.Default("shaman.restoration").healing)
    SW.Set("shaman.restoration", "healing", 3)
    near(LV.SpecWeights("Restoration").healing, 3)
    assert(LV.SpecWeights("Nonsense") == nil)
end

---------------------------------------------------------------- storage
function T.test_only_changes_saved()
    local _, _, SW = setup()
    local key = "shaman.enhancement"
    local def = SW.Default(key)
    -- a weight equal to the default stores nothing
    assert(SW.Set(key, "str", def.str))
    assert(_G.TorporSimDB.weights == nil or _G.TorporSimDB.weights[key] == nil, "nothing stored")
    -- two edits: only the one that differs is stored
    assert(SW.Set(key, "str", def.str + 1)); assert(SW.Set(key, "agi", def.agi))
    local e = _G.TorporSimDB.weights[key]
    local p = e.profiles[e.use]
    assert(count(p) == 1 and near(p.str, def.str + 1), "only str stored")
    assert(e.use ~= "default")
    -- back to the default value: the entry goes
    assert(SW.Set(key, "str", def.str))
    assert(count(e.profiles[e.use]) == 0)
    -- within 1e-9 counts as equal
    assert(SW.Set(key, "agi", def.agi + 1e-10)); assert(count(e.profiles[e.use]) == 0)
    -- a default tuned later still reaches a player who never changed that stat
    assert(SW.Set(key, "crit", def.crit + 2))
    assert(p.hit == nil and p.str == nil)
end

function T.test_set_rejects_bad_values()
    local _, _, SW = setup()
    local k = "shaman.enhancement"
    for _, v in ipairs({ -1, 1001, 1e300, 0 / 0, math.huge, "x" }) do assert(not SW.Set(k, "str", v), tostring(v)) end
    assert(not SW.Set(k, "bogus", 1))
    assert(not SW.Set("bogus.spec", "str", 1))
    assert(_G.TorporSimDB.weights == nil)
    assert(SW.Set(k, "str", 0)) -- zero is a real weight ("I do not want strength")
    near(SW.Weights(k).str, 0)
end

---------------------------------------------------------------- profiles
function T.test_profiles()
    local _, _, SW = setup()
    local k = "shaman.enhancement"
    assert(SW.Profile(k) == "default")
    SW.Set(k, "str", 6)
    local first = SW.Profile(k)
    assert(first ~= "default")
    local second = SW.NewProfile(k, "Raid")
    assert(second == "Raid" and SW.Profile(k) == "Raid")
    near(SW.Weights(k).str, SW.Default(k).str) -- a new profile starts from the default
    SW.Set(k, "agi", 9)
    assert(SW.UseProfile(k, first)); near(SW.Weights(k).str, 6); near(SW.Weights(k).agi, SW.Default(k).agi)
    assert(SW.UseProfile(k, "Raid")); near(SW.Weights(k).agi, 9)
    local names = SW.Profiles(k)
    assert(#names == 2 and names[1] == first or names[2] == first, table.concat(names, ","))
    assert(not SW.UseProfile(k, "nope"))
    assert(SW.DeleteProfile(k, "Raid") and SW.Profile(k) == "default")
    -- names are plain text and unique
    local n1 = SW.NewProfile(k, "|cffff0000Red|r\n[x]") ; assert(not n1:find("[|\n%[]"), n1)
    local n2 = SW.NewProfile(k, "|cffff0000Red|r\n[x]"); assert(n2 ~= n1)
    assert(#SW.NewProfile(k, string.rep("a", 200)) <= 24)
    -- bounded
    for i = 1, 30 do SW.NewProfile(k, "p" .. i) end
    assert(#SW.Profiles(k) <= SW.MAX_PROFILES)
    -- deleting the last profile drops the entry
    for _, n in ipairs(SW.Profiles(k)) do SW.DeleteProfile(k, n) end
    assert(_G.TorporSimDB.weights == nil or _G.TorporSimDB.weights[k] == nil)
end

---------------------------------------------------------------- import
local PAWN = '( Pawn: v1: "Combat": Class=Rogue, Agility=2.5, Strength=1, HitRating=1.2, CritRating=-1000000, Stamina=1e9, Armor=nan, MeleeDps=3 )'
local WOWSIMS = '( WoWSims: v1: "Fire |cffff0000Mage|r": Class=Mage, SpellPower=1, FireSpellPower=0.4, MeleeHitRating=0.5, SpellHitRating=0.9, SpellCritRating=0.6,'
    .. ' MeleeCritRating=0.3, Intellect=0.35, Mystery=5, Spirit=-2 )'

function T.test_import_pawn_and_wowsims()
    local _, _, SW = setup({ class = "Rogue" })
    local ok, info = SW.Import(PAWN, "rogue.combat")
    assert(ok, tostring(info))
    local w = SW.Weights("rogue.combat")
    near(w.agi, 2.5); near(w.str, 1); near(w.hit, 1.2); near(w.dps, 3)
    assert(w.crit == SW.Default("rogue.combat").crit, "negative crit dropped")
    assert(w.sta == SW.Default("rogue.combat").sta, "huge stamina dropped")
    assert(info.dropped == 3 and info.name == "Combat", info.dropped .. " " .. tostring(info.name))
    assert(SW.Profile("rogue.combat") == "Combat")
    -- another class's Pawn scale is refused
    local ok2, why = SW.Import(PAWN, "mage.fire")
    assert(not ok2 and why, "class mismatch refused")
    -- wowsims: melee + spell variants summed, unknown keys dropped, names plain text
    local ok3, info3 = SW.Import(WOWSIMS, "mage.fire")
    assert(ok3, tostring(info3))
    local m = SW.Weights("mage.fire")
    near(m.hit, 1.4); near(m.crit, 0.9); near(m.int, 0.35); near(m.fire, 0.4); near(m.sp, 1)
    assert(m.spi == SW.Default("mage.fire").spi, "negative spirit dropped")
    assert(not info3.name:find("[|%[]") and info3.name:find("Fire", 1, true), info3.name)
    -- garbage
    assert(not SW.Import("hello", "mage.fire"))
    assert(not SW.Import(nil, "mage.fire"))
    assert(not SW.Import('( Pawn: v1: "x": Class=Mage, Nonsense=1 )', "mage.fire"))
    assert(not SW.Import(string.rep("x", 20000), "mage.fire"))
end

function T.test_import_tsw1()
    local _, _, SW = setup()
    local ok, info = SW.Import("TSW1:shaman.restoration:healing=2.5,int=0.7,x_staff=0,bogus=3,spi=-1,mp5=5000", nil)
    assert(ok, tostring(info))
    assert(info.key == "shaman.restoration" and info.dropped == 3, info.key .. " " .. tostring(info.dropped)) -- bogus, negative, huge
    local w = SW.Weights("shaman.restoration")
    near(w.healing, 2.5); near(w.int, 0.7)
    near(SW.Mult("shaman.restoration", "staff"), 0)
    assert(not SW.Import("TSW1:nobody.nothing:str=1", nil))
    -- an export of an unchanged spec (empty body) is accepted: it puts the spec back on the default
    SW.Set("shaman.restoration", "healing", 9)
    local okE, infoE = SW.Import("TSW1:shaman.restoration:", nil)
    assert(okE and infoE.n == 0 and SW.Profile("shaman.restoration") == "default")
end

---------------------------------------------------------------- export
function T.test_export_roundtrip()
    local _, _, SW = setup()
    local k = "warrior.fury"
    SW.Set(k, "str", 2.75); SW.Set(k, "hit", 0.1); SW.Set(k, "sta", 0.3333333333)
    SW.SetMult(k, "dagger", 0)
    local text = SW.ExportTSW1(k)
    assert(text:find("^TSW1:warrior%.fury:"), text)
    assert(not text:find("agi=", 1, true), "only changed values exported: " .. text)
    local before = SW.Weights(k)
    -- another account: nothing stored yet
    local _, _, SW2 = setup()
    local ok, info = SW2.Import(text, nil)
    assert(ok, tostring(info))
    local after = SW2.Weights(k)
    for s, v in pairs(before) do near(after[s], v, 1e-9) end
    for s in pairs(after) do assert(before[s] ~= nil, s) end
    near(SW2.Mult(k, "dagger"), 0)
    -- an unchanged spec exports an empty body
    assert(SW2.ExportTSW1("warrior.arms") == "TSW1:warrior.arms:")
end

function T.test_export_pawn_format()
    local _, LV, SW = setup()
    local k = "shaman.restoration"
    SW.Set(k, "healing", 1.23456); SW.Set(k, "hit", 0.00001); SW.Set(k, "mp5", 0)
    local s = SW.ExportPawn(k)
    assert(s:find('^%( Pawn: v1: "[^"]*": Class=Shaman, '), s)
    assert(s:find("Healing=1.235", 1, true), s)
    assert(not s:find("e%-?%+?%d"), "no exponent: " .. s)
    assert(not s:find("Mp5", 1, true) and not s:find("HitRating", 1, true), "zero stats omitted: " .. s)
    for num in s:gmatch("=([^,%s%)]+)") do assert(num:match("^%d+%.%d%d%d$") or num == "Shaman", num) end
    local w, cls = LV.ParsePawn(s)
    assert(w and cls == "shaman")
    near(w.healing, 1.235)
    -- hit alone: our single hit key stands for hit and spell hit, one HitRating key
    SW.Set(k, "hit", 2)
    assert(SW.ExportPawn(k):find("HitRating=2.000", 1, true))
    local _, n = SW.ExportPawn(k):gsub("HitRating", "")
    assert(n == 1)
    -- and back in through the importer
    local _, _, SW2 = setup()
    assert(SW2.Import(s, k))
    near(SW2.Weights(k).healing, 1.235)
end

---------------------------------------------------------------- spell schools, weapon types
function T.test_spell_school_weights()
    local data = { "500;hands;10;cloth;;fire=10;Q", "501;hands;10;cloth;;frost=10;Q", "502;hands;10;cloth;;sp=6;Q" }
    local _, LV, SW = setup({ class = "Mage", stats = { 0, 0, 0, 100, 0 }, data = data })
    local k = "mage.fire"
    local w = SW.Default(k)
    assert(w.fire and w.fire > 0 and (w.frost or 0) == 0, "Fire mage: fire counts, frost does not")
    local all = SW.Default("mage.arcane")
    assert(all.arcane > 0 and (all.fire or 0) == 0)
    assert(LV.Candidates(60)[1].id == 500) -- 10 fire beats 6 generic, 10 frost is worth nothing
    for _, c in ipairs(LV.Candidates(60)) do if c.id == 501 then assert(c.score == 0) end end
    -- six school keys are editable
    for _, s in ipairs({ "arcane", "fire", "frost", "shadow", "nature", "holy" }) do assert(SW.Set(k, s, 2), s) end
    -- generic spell power counts at least as much as the sum of the school weights
    local r = SW.Weights(k)
    assert(r.sp >= 12 - 1e-9, tostring(r.sp))
end

function T.test_weapon_type_multipliers()
    local data = { "400;oneHand;10;dagger;;str=20;Q", "401;oneHand;10;mace;;str=10;Q", "402;hands;10;leather;;str=5;Q" }
    local _, LV, SW = setup({ data = data })
    local k = "shaman.enhancement"
    local function ids() local t = {}; for _, c in ipairs(LV.Candidates(60)) do t[c.id] = c.score end return t end
    assert(ids()[400] == 40 and ids()[401] == 20)
    assert(SW.SetMult(k, "dagger", 0.5)); near(ids()[400], 20); near(ids()[401], 20)
    assert(SW.SetMult(k, "dagger", 0)); assert(ids()[400] == nil, "0 excludes the type")
    assert(ids()[401] and ids()[402] == 10, "other types and armour are untouched")
    -- stored only when it differs from 1, and the entry goes with the last one
    assert(_G.TorporSimDB.weights[k].mult.dagger == 0)
    assert(SW.SetMult(k, "dagger", 1)); assert(_G.TorporSimDB.weights == nil or _G.TorporSimDB.weights[k] == nil)
    assert(not SW.SetMult(k, "nonsense", 0)); assert(not SW.SetMult(k, "dagger", -1)); assert(not SW.SetMult(k, "dagger", 11))
    -- other specs keep their own multipliers
    SW.SetMult("shaman.elemental", "dagger", 0)
    near(SW.Mult(k, "dagger"), 1); near(SW.Mult("shaman.elemental", "dagger"), 0)
    -- worn weapons and tooltips follow the multiplier too
    assert(LV.UpgradeGain(401) ~= nil)
    SW.SetMult(k, "mace", 0)
    assert(LV.UpgradeGain(401) == nil and LV.TooltipLines(401) == nil)
end

---------------------------------------------------------------- all specs lines
local ALL = { "600;hands;10;leather;;str=10,int=10,sp=10,healing=10;Q", "601;hands;10;leather;;str=20;Q" }
function T.test_all_specs_lines_order()
    local ns, _, SW = setup({ stats = { 100, 0, 0, 50, 0 }, data = ALL })
    -- option off: no lines
    assert(SW.TipLines(600) and #SW.TipLines(600) == 0)
    SW.SetOpt("every_spec", true)
    local l = SW.SpecLines(600)
    local names = {}
    for i, x in ipairs(l) do names[i] = x.spec end
    -- own spec (Enhancement, by the mock's talents) first, then the other specs of the class that gain, in tree order
    assert(table.concat(names, ",") == "Enhancement,Elemental,Restoration", table.concat(names, ","))
    assert(l[1].own and not l[2].own)
    for _, x in ipairs(l) do assert(x.pct >= ns.Level.MIN_PCT) end
    -- an item that only the own spec wants: one line
    local l2 = SW.SpecLines(601)
    assert(#l2 == 1 and l2[1].spec == "Enhancement", #l2)
    -- the spec pick moves "own"
    ns.Level.SetSpecPick(3)
    local n3 = {}
    for i, x in ipairs(SW.SpecLines(600)) do n3[i] = x.spec end
    assert(table.concat(n3, ",") == "Restoration,Enhancement,Elemental" or table.concat(n3, ",") == "Restoration,Elemental,Enhancement", table.concat(n3, ","))
    assert(n3[1] == "Restoration")
    -- tooltip lines carry the spec name and the percent, plain ASCII
    local tl = SW.TipLines(600)
    assert(#tl == 3 and tl[1][1]:find("Restoration", 1, true) and tl[1][1]:find("%%"), tl[1][1])
    for _, t in ipairs(tl) do assert(not t[1]:find("[\128-\255]"), "ASCII only: " .. t[1]) end
    -- every spec reads its own profile
    SW.Set("shaman.elemental", "sp", 0); SW.Set("shaman.elemental", "int", 0)
    local n4 = {}
    for i, x in ipairs(SW.SpecLines(600)) do n4[i] = x.spec end
    assert(not table.concat(n4, ","):find("Elemental"), table.concat(n4, ","))
end

function T.test_all_specs_lines_only_wearable_and_not_secret()
    local data = { "700;head;10;plate;;str=20;Q" } -- plate: a shaman cannot wear it
    local _, _, SW = setup({ data = data })
    SW.SetOpt("every_spec", true)
    assert(#SW.SpecLines(700) == 0)
    assert(#SW.SpecLines(nil) == 0 and #SW.SpecLines(424242) == 0)
end

function T.test_with_weights_restores_state()
    local _, LV, SW = setup({ stats = { 100, 0, 0, 50, 0 }, data = ALL })
    local before, p = LV.Weights(), LV.Power()
    SW.SetOpt("every_spec", true)
    SW.SpecLines(600)
    assert(LV.Weights() == before or LV.Weights().str == before.str)
    near(LV.Power(), p)
    assert(not pcall(LV.WithWeights, "shaman.elemental", SW.Default("shaman.elemental"), 1, function() error("boom") end))
    near(LV.Power(), p)
end

function T.test_tooltip_collector_carries_the_lines()
    setup({ stats = { 100, 0, 0, 50, 0 }, data = ALL })
    local ns = Mock.load("Json", "Export", "Level", "StatWeights", "Tooltip")
    ns.ItemData = ALL
    local TT = ns.Tooltip
    local function texts(full) local o = {}; for i, l in ipairs(TT.Lines(600, full)) do o[i] = l[1] end return table.concat(o, "|") end
    assert(not texts(true):find("Elemental"), "option off: no spec lines")
    ns.StatWeights.SetOpt("every_spec", true)
    local t = texts(true)
    local a, b, c = t:find("Enhancement"), t:find("Elemental"), t:find("Restoration")
    assert(a and b and c and a < b and b < c, t)
    local found = false
    for _, name in ipairs(TT.ORDER) do if name == "specs" then found = true end end
    assert(found)
end

function T.test_played_spec_with_pick()
    local _, LV = setup({ class = "Druid" })
    LV.SetSpecPick(3); assert(LV.PlayedSpec() == "Restoration")
    LV.SetSpecPick(4); assert(LV.PlayedSpec() == "Feral Tank")
    LV.SetSpecPick(nil); assert(LV.PlayedSpec() ~= nil)
end

function T.test_pawn_missing_stats_are_zero()
    local _, _, SW = setup({ class = "Rogue" })
    local k = "rogue.combat"
    local def = SW.Default(k)
    assert(def.crit > 0 and def.hit > 0 and def.dps > 0)
    assert(SW.Import('( Pawn: v1: "Two": Class=Rogue, Strength=1, Agility=0.5 )', k))
    local w = SW.Weights(k)
    near(w.str, 1); near(w.agi, 0.5)
    for _, s in ipairs({ "crit", "hit", "dps", "ap" }) do near(w[s] or 0, 0) end
    -- a stat the text names but is dropped (negative) keeps its default
    assert(SW.Import('( Pawn: v1: "Three": Class=Rogue, Strength=1, CritRating=-5 )', k))
    near(SW.Weights(k).crit, def.crit); near(SW.Weights(k).agi or 0, 0)
    -- wowsims: the same rule
    assert(SW.Import('( WoWSims: v1: "w": Class=Rogue, Agility=2 )', k))
    near(SW.Weights(k).hit or 0, 0)
    -- TSW1 stays an overlay on the default
    assert(SW.Import("TSW1:rogue.combat:agi=3", nil))
    near(SW.Weights(k).hit, def.hit); near(SW.Weights(k).agi, 3)
end

function T.test_pawn_roundtrip_with_zero_weight()
    local _, _, SW = setup()
    local k = "shaman.restoration"
    SW.Set(k, "mp5", 0); SW.Set(k, "healing", 2)
    local before = SW.Weights(k)
    local s = SW.ExportPawn(k)
    local _, _, SW2 = setup()
    assert(SW2.Import(s, k))
    local after = SW2.Weights(k)
    for st, v in pairs(before) do near(after[st] or 0, math.floor(v * 1000 + 0.5) / 1000, 1e-9) end
    near(after.mp5 or 0, 0)
end

function T.test_wowsims_bad_parts_dropped_before_summing()
    local _, _, SW = setup({ class = "Mage" })
    local ok, info = SW.Import('( WoWSims: v1: "x": Class=Mage, SpellHitRating=1, MeleeHitRating=-5, SpellCritRating=0.5, MeleeCritRating=inf, Nope=1 )', "mage.fire")
    assert(ok)
    near(SW.Weights("mage.fire").hit, 1); near(SW.Weights("mage.fire").crit, 0.5)
    assert(info.dropped == 3, info.dropped) -- -5, inf, Nope
end

function T.test_import_is_one_change()
    local ns, LV, SW = setup({ class = "Mage" })
    local n = 0
    local orig = LV.WeightsChanged
    LV.WeightsChanged = function() n = n + 1; return orig() end
    assert(SW.Import("TSW1:mage.fire:sp=2,int=1,crit=3,hit=4,x_wand=0,x_staff=2", nil))
    assert(n == 1, n)
    n = 0; SW.Set("mage.fire", "sta", 3); assert(n >= 1)
end

function T.test_explicit_sp_beats_school_floor()
    local _, _, SW = setup({ class = "Mage" })
    local k = "mage.fire"
    for _, s in ipairs({ "fire", "frost" }) do SW.Set(k, s, 2) end
    assert(SW.Weights(k).sp >= 4 - 1e-9) -- nothing typed for sp: floor
    SW.Set(k, "sp", 0)
    near(SW.Weights(k).sp, 0) -- typed 0 stays
end

function T.test_linkcand_with_given_weights_has_no_multiplier()
    -- explicit weights (off-spec gear sets, Rolls.lua) are scored as before: Rolls' set totals use LV.Score without multipliers,
    -- so a candidate with a multiplier would mix two bases (dagger = 0 would zero every off-spec gain)
    local data = { "400;oneHand;10;dagger;;str=20;Q" }
    local _, LV, SW = setup({ data = data })
    SW.SetMult("shaman.enhancement", "dagger", 0)
    local c = LV.LinkCand(link(400), { str = 1 })
    near(c.score, 20)
    near(c.score, LV.Score(c.stats, "oneHand", { str = 1 }))
    near(LV.LinkCand(link(400)).score, 0) -- your own weights: the multiplier counts
end

function T.test_pawn_named_keys_come_from_the_text()
    local _, _, SW = setup({ class = "Rogue" })
    local k = "rogue.combat"
    local ok, info = SW.Import('( Pawn: v1: "n": Class=Rogue, Agility=1, SpellHitRating=1.5, Dps=3, Bogus=2 )', k)
    assert(ok)
    local w = SW.Weights(k)
    near(w.hit, 1.5); near(w.dps, 3); near(w.crit or 0, 0)
    assert(info.dropped == 1, info.dropped) -- Bogus
    -- naming a school keeps the generic spell power weight
    local _, _, SW2 = setup({ class = "Mage" })
    assert(SW2.Import('( WoWSims: v1: "m": Class=Mage, FireSpellDamage=1, Intellect=1 )', "mage.fire"))
    assert(SW2.Weights("mage.fire").sp >= 1, tostring(SW2.Weights("mage.fire").sp))
    local st = _G.TorporSimDB.weights["mage.fire"]
    assert(st.profiles[st.use].sp == nil, "sp not zeroed")
end

function T.test_mult_does_not_reread_talents_per_item()
    local data = {}
    for i = 1, 300 do data[i] = string.format("%d;hands;10;leather;;str=%d;Q", 1000 + i, i % 7 + 1) end
    local data2 = { "5000;oneHand;10;mace;;str=5;Q" }
    for _, d in ipairs(data2) do data[#data + 1] = d end
    local ns, LV = setup({ data = data })
    local calls = 0
    local orig = ns.CollectTalents
    ns.CollectTalents = function(...) calls = calls + 1; return orig(...) end
    LV.Candidates(60)
    assert(calls <= 6, "talents read " .. calls .. " times")
end

function T.test_import_batch_survives_an_error()
    local ns, LV, SW = setup({ class = "Mage" })
    local n = 0
    local orig = LV.WeightsChanged
    LV.WeightsChanged = function() n = n + 1; return orig() end
    local realSet = SW.Set
    SW.Set = function() error("boom") end
    local ok, why = SW.Import("TSW1:mage.fire:sp=2", nil)
    SW.Set = realSet
    assert(not ok and why, tostring(why))
    n = 0
    assert(SW.Set("mage.fire", "int", 5))
    assert(n >= 1, "changes are not stuck in a batch")
end

function T.test_label_names_the_weights_spec()
    local _, LV = setup({})
    _G.TorporSimDB.plan = { meta = { spec = "Restoration" }, pawn = '( Pawn: v1: "x": Class=mage, Intellect=1 )' } -- other class: ignored
    local _, label = LV.Weights()
    assert(label == "default Enhancement weights", label)
    LV.SetSpecPick(1)
    assert(select(2, LV.Weights()) == "default Elemental weights")
end

function T.test_page_field_untouched_makes_no_profile()
    local ns, _, SW = setup()
    local W = dofile(Mock.addon_dir .. "/../tests/wow_frames.lua").install()
    assert(loadfile(Mock.addon_dir .. "/Theme.lua"))("TorporSim", ns)
    _G.TorporSim = ns
    local pane = _G.CreateFrame("Frame", nil, _G.UIParent); pane:SetSize(640, 420)
    assert(SW.Build(pane))
    local r = SW.PageState().rows[1]
    r.box:GetScript("OnEditFocusLost")(r.box) -- focus passes through the field, nothing typed
    assert(SW.Profile("shaman.enhancement") == "default" and (_G.TorporSimDB.weights == nil))
    r.box:SetText("7"); r.box:GetScript("OnEscapePressed")(r.box)
    assert(_G.TorporSimDB.weights == nil and r.box:GetText() == r.shown)
    assert(W)
end

-- the BiS auto list and the Gear Planner wishlist score with the same multipliers as the suggestions
function T.test_bis_auto_list_uses_weapon_multipliers()
    local data = { "301;oneHand;10;mace;;str=5;Q", "303;oneHand;10;axe;;str=3;Q" }
    for _, m in ipairs({ 0.5, 0 }) do
        local ns, LV, SW = setup({ level = 15, gear = { [16] = 301 }, data = data })
        ns.notices = {}
        ns.Theme = { Notice = function() end }
        assert(loadfile(Mock.addon_dir .. "/Import.lua"))("TorporSim", ns)
        assert(loadfile(Mock.addon_dir .. "/BiS.lua"))("TorporSim", ns)
        SW.SetMult("shaman.enhancement", "mace", m)
        local B = ns.BiS
        local l = B.Get(B.AutoList())
        B.Refill(l)
        assert(l.slots["16"] and l.slots["16"][1] == 303, "mace x" .. m .. " is worth less than the axe: " .. tostring(l.slots["16"] and l.slots["16"][1]))
    end
end

function T.test_wishlist_gain_uses_weapon_multipliers()
    local data = { "400;oneHand;10;mace;;str=10;Q", "401;oneHand;10;mace;;str=20;Q" }
    local function page(mult)
        Mock.reset({ globals = { UnitLevel = function() return 30 end } })
        _G.TorporSimCharDB, _G.TorporSimDB, _G.GetItemStats = nil, nil, nil
        _G.UnitStat = nil
        _G.GetInventoryItemLink = function(_, sl) return sl == 16 and link(400) or nil end
        local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "Panels", "Data")
        ns.ItemData = data
        for _, f in ipairs({ "Level", "StatWeights", "BiS", "ArmoryView", "Planner", "GearSets" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
        ns.Journal = { FavIds = function() return { 401 } end, IsFav = function() return false end }
        ns.Market = { Price = function() return nil end }
        ns.StatWeights.SetMult("shaman.enhancement", "mace", mult)
        return ns.Planner.Rows({ tab = "wish" })
    end
    local r = page(1); assert(r[1] and r[1].val:find("+20.0", 1, true), tostring(r[1] and r[1].val))
    r = page(0.5); assert(r[1] and r[1].val:find("+10.0", 1, true), "worn 10, wished 20 at x0.5: " .. tostring(r[1] and r[1].val))
    r = page(0); assert(r[1] and r[1].val == "", "excluded type: no gain shown: " .. tostring(r[1] and r[1].val))
end

function T.test_gearset_delta_uses_weapon_multipliers()
    local data = { "400;oneHand;10;mace;;str=10;Q", "401;oneHand;10;mace;;str=20;Q" }
    local ns, _, SW = setup({ data = data })
    for _, f in ipairs({ "BiS", "ArmoryView", "Planner", "GearSets" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    SW.SetMult("shaman.enhancement", "mace", 0.5)
    local G = ns.GearSets
    assert(G.ScoreOf, "GearSets exposes its scorer")
    near(G.ScoreOf(401), 20) -- 40 raw x 0.5
end

---------------------------------------------------------------- druid, options
function T.test_druid_feral_tank_pick()
    local _, LV, SW = setup({ class = "Druid" })
    LV.SetSpecPick(4)
    assert(LV.SpecPick() == 4 and LV.SpecName() == "Feral Tank", LV.SpecName())
    assert(LV.Weights().dodge ~= nil)
    LV.SetSpecPick(2)
    assert(LV.SpecName() == "Feral" and LV.Weights().dodge == nil)
    near(LV.Weights().agi, SW.Default("druid.feral").agi)
    -- four picks only for druids
    local _, LV2 = setup({ class = "Warrior" })
    LV2.SetSpecPick(4); assert(LV2.SpecPick() == nil)
end

function T.test_options_stored_only_when_changed()
    local _, _, SW = setup()
    assert(SW.Opt("every_spec") == false)
    SW.SetOpt("every_spec", true)
    assert(SW.Opt("every_spec") == true)
    SW.SetOpt("every_spec", false)
    assert(_G.TorporSimDB.weightsOpt == nil or next(_G.TorporSimDB.weightsOpt) == nil)
    assert(not SW.SetOpt("bogus", true))
end

function T.test_corrupt_saved_data_is_ignored()
    local _, LV, SW = setup({ db = { weights = { ["shaman.enhancement"] = { use = "x", profiles = { x = { str = "bad", agi = -4, sta = 1e99, nope = 1 } }, mult = { dagger = "z" } },
        ["junk"] = 5, ["shaman.elemental"] = "str" }, weightsOpt = 7 } })
    local w = SW.Weights("shaman.enhancement")
    near(w.str, SW.Default("shaman.enhancement").str); near(w.agi, SW.Default("shaman.enhancement").agi)
    near(SW.Mult("shaman.enhancement", "dagger"), 1)
    assert(SW.Weights("shaman.elemental").sp ~= nil and SW.Opt("every_spec") == false)
    assert(LV.Weights())
end

---------------------------------------------------------------- the page and John's tools
function T.test_page_model()
    local _, _, SW = setup()
    local k = "shaman.enhancement"
    SW.Set(k, "str", 6)
    local m = SW.PageModel(k)
    assert(m.specName == "Enhancement" and m.profile ~= "default")
    local row
    for _, r in ipairs(m.rows) do if r.stat == "str" then row = r end end
    assert(row and row.value == 6 and row.default == SW.Default(k).str and row.changed and row.label and row.frac > 0 and row.frac <= 1)
    local other
    for _, r in ipairs(m.rows) do if r.stat == "agi" then other = r end end
    assert(not other.changed)
    local seen = {}
    for _, r in ipairs(m.rows) do assert(not seen[r.stat], "once: " .. r.stat); seen[r.stat] = true end
    assert(#m.mults > 0 and m.mults[1].kind and m.mults[1].value == 1)
    for _, r in ipairs(m.rows) do assert(not r.label:find("[\128-\255]"), "font lacks these characters: " .. r.label) end
end

function T.test_page_build_and_edit()
    local ns, _, SW = setup()
    local Mock2 = Mock
    local W = dofile(Mock2.addon_dir .. "/../tests/wow_frames.lua").install()
    for _, f in ipairs({ "Theme" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    _G.TorporSim = ns
    local pane = _G.CreateFrame("Frame", nil, _G.UIParent)
    pane:SetSize(640, 420)
    assert(SW.Build(pane))
    assert(SW.Refresh)
    SW.Refresh()
    local v = SW.PageState()
    assert(v and v.key == "shaman.enhancement" and #v.rows == 28)
    local shown = 0
    for _, r in ipairs(v.rows) do if r.frame:IsShown() then shown = shown + 1 end end
    assert(shown > 5 and shown < 28, "only the stats the spec uses: " .. shown)
    -- typing a number in a field and pressing Enter stores it (as a new profile), and the field shows it
    local r1 = v.rows[1]
    assert(r1.stat == "str")
    r1.box:SetText("5")
    r1.box:GetScript("OnEnterPressed")(r1.box)
    near(SW.Weights("shaman.enhancement").str, 5)
    assert(SW.Profile("shaman.enhancement") ~= "default")
    assert(r1.box:GetText() == "5", r1.box:GetText())
    -- a bad value is refused and the field goes back
    r1.box:SetText("5000"); r1.box:GetScript("OnEnterPressed")(r1.box)
    near(SW.Weights("shaman.enhancement").str, 5); assert(r1.box:GetText() == "5")
    -- export into the copy box, change, import it back
    v.box:SetText(SW.ExportTSW1(v.key))
    assert(v.box:GetText():find("^TSW1:shaman%.enhancement:str=5"), v.box:GetText())
    -- the visible text carries no symbol the game font lacks
    for _, o in ipairs(W.S.objects) do
        local t = o._text
        if type(t) == "string" then assert(not t:find("\226[\128-\191]"), "symbol outside the font: " .. t) end
    end
end

function T.test_john_tools_privacy()
    local ns, _, SW = setup()
    ns.Settings = { Get = function() return nil end, Defaults = function() return {} end, CHECKS = {} }
    assert(loadfile(Mock.addon_dir .. "/Json.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local TL = ns.Tools
    SW.Set("shaman.enhancement", "str", 6.5)
    local r = TL.Call("weights.list", {})
    assert(r.ok, tostring(r.err))
    local j = ns.Json.encode(r.r)
    assert(not j:find("6.5", 1, true) and not j:find("My weights", 1, true), "no weights, no profile names: " .. j)
    assert(r.r.spec == "Enhancement" and r.r.profiles == 1 and r.r.changed == 1)
    -- nothing that changes weights runs without the player's click
    local p = TL.Call("weights.reset_default", {})
    assert(p.ok and p.r.prepared and SW.Profile("shaman.enhancement") ~= "default")
    assert(TL.Click(1)); assert(SW.Profile("shaman.enhancement") == "default")
    local q = TL.Call("weights.every_spec", {})
    assert(q.ok and SW.Opt("every_spec") == false); TL.Click(1); assert(SW.Opt("every_spec") == true)
    for _, d in ipairs(TL.List()) do
        if d.name:find("^weights%.") then assert(d.kind == "read" or d.kind == "prepare" or d.name == "weights.open", d.name .. " " .. d.kind) end
    end
    -- no value of the weights is in any registry description (training rows are generated from them)
    for _, d in ipairs(TL.List()) do if d.name:find("^weights%.") then assert(not (d.desc or ""):find("%d%.%d")) end end
end

return T
