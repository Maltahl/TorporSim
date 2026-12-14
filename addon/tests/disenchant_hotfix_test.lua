-- 4.21 P5.1: the Dec 11-12 disenchant hotfixes (master prompt PHASE 5.2). Crafted raid items (Artisan's Tier,
-- LimitCategory 708) no longer grant a Malleable Essence of Nature (274030), so D.Parts filters it out for crafted
-- raid items even when the observed band still lists it; and the three new raids (Barrow Deeps, Hyjal Summit,
-- Onyxia's Lair) carry a "Hold Raid Drops Until Dec 14 Rework" badge until the Monday Dec 14 scan diff lands.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "Disenchant")
    return ns, ns.Disenchant
end

local function has(parts, id)
    for _, p in ipairs(parts or {}) do if p[1] == id then return true end end
    return false
end

function T.test_malleable_essence_is_a_known_material_and_filtered_for_crafted_raid()
    local _, D = setup()
    eq(D.NAMES[274030], "Malleable Essence of Nature")
    eq(D.MATS[274030], true)
    -- the observed band may still list 274030 from before the hotfix; a crafted raid item must not
    _G.TorporSimDB.de = { plain = { ["q4:a:61+"] = { n = 12, out = { [20725] = 1, [274030] = 1 } } } }
    local parts = D.Parts(70, 4, 4, nil, false)
    local found = false
    for _, p in ipairs(parts or {}) do if p[1] == 274030 then found = true end end
    assert(found, "the pre-hotfix observed result still carries it for a normal item")
    local craft = D.Parts(70, 4, 4, nil, true)
    eq(has(craft, 274030), false, "a crafted raid item never yields it")
    eq(has(craft, 20725), true, "the rest of the yield is untouched")
end

function T.test_crafted_raid_predicate_reads_limit_category_708()
    local _, D = setup()
    eq(D.CraftRaid({ limit = 708 }), true)
    eq(D.CraftRaid({ limit = 707 }), false)
    eq(D.CraftRaid(nil), false)
end

function T.test_hold_badges_the_three_new_raids_until_dec_14()
    local _, D = setup()
    local before = os.time({ year = 2026, month = 12, day = 12, hour = 12 })
    local after = os.time({ year = 2026, month = 12, day = 15, hour = 12 })
    eq(D.HoldBadge("The Barrow Deeps", before), "Hold Raid Drops Until Dec 14 Rework")
    eq(D.HoldBadge("Hyjal Summit", before), "Hold Raid Drops Until Dec 14 Rework")
    eq(D.HoldBadge("Onyxia's Lair", before), "Hold Raid Drops Until Dec 14 Rework")
    eq(D.HoldBadge("The Barrow Deeps", after), nil, "the Monday rework has landed")
    eq(D.HoldBadge("Scholomance", before), nil, "an old raid needs no hold")
end

return T