-- F371: GuildData's aura accessor over TorporSim_Guild's Auras.lua (G.auras = { cats, f = {[spellID] = bits}, n = names, credit }).
-- Fake data only; the producer is covered by tests/guild-addon-auras.test.js. The engine must work without the pack: every call answers "unknown".
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local combat

local function fake()
    -- bit order comes from cats; this fake uses a different order than the builder on purpose
    return { meta = { build = "2026-12-11", ver = 1 },
        auras = { cats = { "root", "stun", "magic", "incapacitate" }, f = { [853] = 1 + 2, [118] = 4 + 8, [122] = 1 + 4, [999] = 0 }, n = { [853] = "Hammer of Justice", [118] = "Polymorph" }, credit = "wago" } }
end
local function setup(data)
    Mock.reset({})
    combat = false
    _G.InCombatLockdown = function() return combat end
    _G.TorporSimGuildData, _G.C_AddOns, _G.GetAddOnInfo, _G.issecretvalue = nil, nil, nil, nil
    if data then _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = data; return true end } end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "GuildData")
    return ns.GD
end

function T.test_aura_flags_by_category_name_from_the_packs_order()
    local GD = setup(fake())
    assert(GD.AuraHas(853, "stun") and GD.AuraHas(853, "root"))
    assert(not GD.AuraHas(853, "magic") and not GD.AuraHas(853, "incapacitate"))
    assert(GD.AuraHas(118, "incapacitate") and GD.AuraHas(118, "magic") and not GD.AuraHas(118, "root"))
    assert(GD.AuraHas(118, "bleed") == false, "a category the pack lacks is false, not an error")
    assert(GD.AuraHas(12345, "stun") == false, "unknown spell")
    assert(GD.AuraName(118) == "Polymorph" and GD.AuraName(122) == nil)
end

function T.test_aura_list_sorted_and_cached()
    local GD = setup(fake())
    local l = GD.AuraList("root")
    assert(#l == 2 and l[1] == 122 and l[2] == 853, table.concat(l, ","))
    assert(GD.AuraList("root") == l, "cached: the container include filter can reuse it")
    assert(#GD.AuraList("bleed") == 0 and #GD.AuraList("nope") == 0)
end

function T.test_without_the_pack_everything_is_unknown()
    local GD = setup(nil)
    assert(GD.AuraHas(853, "stun") == false and GD.AuraName(853) == nil and #GD.AuraList("stun") == 0)
    GD = setup({ meta = { build = "2026-12-11" } }) -- an older TorporSim_Guild without Auras.lua
    assert(GD.AuraHas(853, "stun") == false and #GD.AuraList("stun") == 0)
end

function T.test_never_loads_in_combat_and_secret_ids_are_unknown()
    local GD = setup(fake())
    combat = true
    assert(GD.AuraHas(853, "stun") == false, "no LoadAddOn in combat")
    combat = false
    assert(GD.AuraHas(853, "stun"))
    combat = true
    assert(GD.AuraHas(853, "stun"), "already loaded: answers in combat")
    _G.issecretvalue = function(v) return v == 853 end
    assert(GD.AuraHas(853, "stun") == false and GD.AuraName(853) == nil, "a secret spell ID is never used as a key")
    assert(GD.AuraHas(118, "magic"))
end

for k, f in pairs(T) do
    T[k] = function()
        local snap = {}
        for g, v in pairs(_G) do snap[g] = v end
        local ok, err = pcall(f)
        for g in pairs(_G) do if snap[g] == nil then _G[g] = nil end end
        for g, v in pairs(snap) do _G[g] = v end
        if not ok then error(err, 0) end
    end
end

return T
