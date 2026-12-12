-- RoleRules.lua (F411): Group Finder role rules (spec lfg-group-finder.md section 5). Pure module: taunt data, tree roles,
-- dungeon-order cutoffs, tank / heal ranks and tags, slot filling, sorting, composer offers, and John's lfg.roles_for.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load()
    Mock.reset()
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "TauntSpells", "RoleRules", "RoleTools")
    return ns, ns.RoleRules
end

-- guild-data shaped instance rows (n, lv "lo-hi", r raid flag); levels as the dungeon journal lists them
local DUNGEONS = {
    { n = "Blackrock Depths", lv = "52-60" }, { n = "Lower Blackrock Spire", lv = "55-60" },
    { n = "Deadmines", lv = "17-24" }, { n = "Wailing Caverns", lv = "17-24" }, { n = "Gnomeregan", lv = "29-38" },
    { n = "Scarlet Monastery - Cathedral", lv = "38-46" }, { n = "Uldaman", lv = "41-51" },
    { n = "The Temple of Atal'Hakkar", lv = "45-55" }, { n = "Zul'Farrak", lv = "44-54" },
    { n = "Test Raid", lv = "60-60", r = 1 },
}
local function ctx(dungeon) return { dungeons = DUNGEONS, dungeon = dungeon } end

function T.test_cutoffs_from_data_order()
    local _, R = load()
    local order = {}
    for _, d in ipairs(R.Order(DUNGEONS)) do order[#order + 1] = d.n end
    eq(order[#order], "Lower Blackrock Spire", "raids are not in the dungeon order, LBRS last")
    eq(R.Open("tank", DUNGEONS, "Sunken Temple"), true, "Sunken Temple is the tank anchor (alias of the data name)")
    eq(R.Open("tank", DUNGEONS, "Deadmines"), true)
    eq(R.Open("tank", DUNGEONS, "Blackrock Depths"), false)
    eq(R.Open("tank", DUNGEONS, "Lower Blackrock Spire"), false)
    eq(R.Open("heal", DUNGEONS, "Scarlet Monastery - Cathedral"), true, "Cathedral is the heal anchor")
    eq(R.Open("heal", DUNGEONS, "Uldaman"), false, "the next dungeon after Cathedral in level order")
    eq(R.Open("heal", DUNGEONS, "Test Raid"), false, "a raid is never open")
    eq(R.Open("tank", DUNGEONS, "Nowhere"), false, "unknown dungeon: not open, the leader judges")
end

function T.test_prot_paladin_dedicated_at_all_levels()
    local _, R = load()
    local p = { class = "PALADIN", tree = "Protection", taunt = true }
    for _, d in ipairs({ "Deadmines", "Blackrock Depths", "Lower Blackrock Spire" }) do
        local rank, tag = R.Tank(p, ctx(d))
        eq(rank, 1, d); eq(tag, "dedicated", d)
    end
end

function T.test_taunt_from_spellbook_not_class()
    local ns, R = load()
    -- a class nobody lists, with a known taunt id: taunt rank
    local known = { [355] = true }
    local api = { IsSpellKnown = function(id) return known[id] == true end }
    eq(R.HasTaunt(api), true, "Taunt 355 known")
    local rank, tag = R.Tank({ class = "FAKE", tree = "Fury", taunt = R.HasTaunt(api) }, ctx("Blackrock Depths"))
    eq(rank, 2); eq(tag, "taunt")
    -- a warrior with no taunt known is not a taunt tank
    known = {}
    eq(R.HasTaunt(api), false)
    local r2, t2 = R.Tank({ class = "WARRIOR", tree = "Fury", taunt = false }, ctx("Blackrock Depths"))
    eq(r2, 4); eq(t2, "tank?", "no taunt, no cutoff room: a guess")
    -- IsPlayerSpell is the fallback, an erroring API counts as not known
    eq(R.HasTaunt({ IsPlayerSpell = function(id) return id == 6795 end }), true)
    eq(R.HasTaunt({ IsSpellKnown = function() error("boom") end }), false)
    eq(R.HasTaunt({}), false)
    eq(type(ns.TauntSpells.ids), "table")
end

function T.test_shaman_tank_whisper_sunken_temple_fills_slot()
    local _, R = load()
    local res = R.Resolve("tank", { class = "SHAMAN", tree = "Enhancement", taunt = false }, ctx("Sunken Temple"))
    eq(res.role, "tank"); eq(res.rank, 3); eq(res.tag, "can tank here"); eq(res.fills, true)
end

function T.test_shaman_tank_whisper_brd_flagged_tank_q()
    local _, R = load()
    local res = R.Resolve("tank", { class = "SHAMAN", tree = "Enhancement", taunt = false }, ctx("Blackrock Depths"))
    eq(res.tag, "tank?"); eq(res.fills, false, "a ? tag does not fill the slot")
    -- the player's own shared claim (card) restores rank 3 with the tag
    local res2 = R.Resolve("tank", { class = "SHAMAN", tree = "Enhancement", taunt = false, claims = true }, ctx("Blackrock Depths"))
    eq(res2.rank, 3); eq(res2.tag, "can tank here"); eq(res2.fills, true)
    -- someone we know nothing about
    eq(R.Resolve("tank", {}, ctx("Deadmines")).tag, "tank")
    eq(R.Resolve("tank", {}, ctx("Deadmines")).fills, true)
    eq(R.Resolve("tank", {}, ctx("Blackrock Depths")).tag, "tank?")
end

function T.test_prot_warrior_beats_level40_shaman_both_listed()
    local _, R = load()
    local list = {
        { name = "Shammy", class = "SHAMAN", tree = "Enhancement", taunt = false },
        { name = "Wally", class = "WARRIOR", tree = "Protection", taunt = true },
        { name = "Fury", class = "WARRIOR", tree = "Fury", taunt = true },
    }
    local out = R.Sort(list, "tank", ctx("Sunken Temple"))
    eq(out[1].name, "Wally"); eq(out[2].name, "Fury"); eq(out[3].name, "Shammy")
    eq(#list, 3, "nobody hidden"); eq(list[1].name, "Shammy", "input not mutated")
end

function T.test_holy_priest_beats_ret_paladin_heal_slots()
    local _, R = load()
    local list = {
        { name = "Ret", class = "PALADIN", tree = "Retribution" },
        { name = "Holy", class = "PRIEST", tree = "Holy" },
    }
    local out = R.Sort(list, "heal", ctx("Scarlet Monastery - Cathedral"))
    eq(out[1].name, "Holy"); eq(out[2].name, "Ret")
    local rank, tag = R.Heal(list[1], ctx("Scarlet Monastery - Cathedral"))
    eq(rank, 2); eq(tag, "offheal")
end

function T.test_ret_paladin_offheal_fills_heal_slot_at_cathedral()
    local _, R = load()
    local res = R.Resolve("heal", { class = "PALADIN", tree = "Retribution" }, ctx("Scarlet Monastery - Cathedral"))
    eq(res.rank, 2); eq(res.tag, "offheal"); eq(res.fills, true)
    local up = R.Resolve("offheal", { class = "PALADIN", tree = "Retribution" }, ctx("Scarlet Monastery - Cathedral"))
    eq(up.fills, true, "an 'offheal' whisper reads like heal")
end

function T.test_ret_paladin_heal_q_above_cathedral()
    local _, R = load()
    local res = R.Resolve("heal", { class = "PALADIN", tree = "Retribution" }, ctx("Uldaman"))
    eq(res.tag, "heal?"); eq(res.fills, false)
    -- a real healer is never flagged
    local h = R.Resolve("heal", { class = "PRIEST", tree = "Discipline" }, ctx("Blackrock Depths"))
    eq(h.rank, 1); eq(h.tag, "healer"); eq(h.fills, true)
end

function T.test_shadow_priest_offheal_open_below_cutoff()
    local _, R = load()
    local rank, tag = R.Heal({ class = "PRIEST", tree = "Shadow" }, ctx("Deadmines"))
    eq(rank, 2); eq(tag, "offheal")
    -- a warrior has no healing tree: never an offheal
    local r2, t2 = R.Heal({ class = "WARRIOR", tree = "Arms" }, ctx("Deadmines"))
    eq(r2, nil); eq(t2, nil)
end

function T.test_composer_offers_tank_level40_shaman()
    local _, R = load()
    local o = R.Offers({ class = "SHAMAN", tree = "Enhancement" }, ctx("Sunken Temple"))
    eq(o[1].role, "tank"); eq(o[1].hint, nil)
    local above = R.Offers({ class = "SHAMAN", tree = "Enhancement" }, ctx("Blackrock Depths"))
    eq(above[1].role, "tank"); eq(above[1].hint, "hybrid, can tank", "above the cutoff: offered with a hint, never refused")
end

function T.test_composer_offers_heal_offheal_level32_ret_paladin()
    local _, R = load()
    local o = R.Offers({ class = "PALADIN", tree = "Retribution" }, ctx("Scarlet Monastery - Cathedral"))
    local roles = {}
    for _, e in ipairs(o) do roles[e.role] = e end
    eq(roles["heal/offheal"] ~= nil, true); eq(roles["heal/offheal"].hint, nil)
    local above = R.Offers({ class = "PALADIN", tree = "Retribution" }, ctx("Uldaman"))
    for _, e in ipairs(above) do if e.role == "heal/offheal" then roles.above = e end end
    eq(roles.above.hint, "hybrid, can offheal")
    eq(#R.Offers({ class = "MAGE", tree = "Fire" }, ctx("Deadmines")), 0, "a mage offers neither")
end

function T.test_main_tree_leftmost_on_tie()
    local _, R = load()
    eq(R.MainTree({ 10, 31, 5 }), 2)
    eq(R.MainTree({ 20, 20, 0 }), 1, "tie: leftmost")
    eq(R.MainTree({ 0, 0, 0 }), nil, "no points, no spec")
    eq(R.MainTree(nil), nil)
    eq(R.TreeRole("DRUID", "Feral"), "tank"); eq(R.TreeRole("DRUID", "Restoration"), "heal"); eq(R.TreeRole("PRIEST", "Shadow"), "damage")
    eq(R.TreeRole("PALADIN", 2), "tank", "by tree index too")
end

function T.test_john_lfg_roles_for_is_read_only()
    local ns = load()
    local TL = ns.Tools
    local def = TL.reg["lfg.roles_for"]
    assert(def, "registered"); eq(def.kind, "read")
    local r = TL.Call("lfg.roles_for", { role = "tank", class = "SHAMAN", dungeon = "Sunken Temple" })
    eq(r.ok, true, tostring(r.err)); eq(r.r.tag ~= nil, true)
    eq(TL.Call("lfg.roles_for", { role = "dps" }).ok, false, "enum refused")
    for name in pairs(TL.reg) do if name:match("^lfg%.") then eq(TL.ProtectedName(name), false, name) end end
end

return T
