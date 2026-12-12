-- F157 All-items source reverse lookup + wishlist jump (Journal.lua: J.Facts / J.FindLoot / J.Sources / J.WishlistJump, John tools
-- journal.sources and journal.wishlist_jump). Spec naowh-journal-deltas.md C (stat/resist AND, level bands, cap 50 + "N more").
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local XN = "Placeholder Raid" -- set in setup() from the filter list (J.EXCLUDED[1]); never typed here
local function fake()
    return { meta = { build = "x", ver = 1 }, inst = {
        { n = "Hall of Thanes", lv = "13-20", b = { { n = "Magmatus", l = {
            { id = 1, n = "Fire Girdle", s = "Waist", p = 12 }, { id = 2, n = "Tough Belt", s = "Waist", p = 30 },
            { id = 3, n = "Staff of Flames", s = "Two-Hand", p = 5 }, { id = 4, n = "Mystery", s = "Waist" } } } } },
        { n = "Stratholme", lv = "58-60", b = { { n = "Baron", l = { { id = 1, n = "Fire Girdle", s = "Waist", p = 2 }, { id = 5, n = "Heal Ring", s = "Finger", p = 8 }, { id = 8, n = "Fire Wand", s = "Ranged", p = 3 } } } } },
        { n = XN, lv = "60", r = true, b = { { n = "Magmadar", l = { { id = 6, n = "Core Ring", s = "Finger", p = 10 } } } } },
    } }
end
local DATA
local function mkdata() DATA = { "1;waist;15;cloth;;int=5,sta=4,fire=20,shadow=10;Hall of Thanes - Magmatus (12.0%);", "2;waist;18;mail;;sta=9,fire=5;Hall of Thanes - Magmatus (30.0%);",
    "3;twoHand;20;staff;;int=12,sp=20;Hall of Thanes - Magmatus (5.0%);", "5;finger;60;;;healing=30,sta=5;Stratholme - Baron (8.0%);", "8;ranged;55;;;firedmg=30;Stratholme - Baron (3.0%);",
    "6;finger;60;;;sta=9,fire=10;" .. XN .. " - Magmadar (10.0%);", "7;neck;40;;;sta=3;Vendor: Smith (Ironforge);" } end

local function setup()
    Mock.reset()
    _G.TorporSimGuildData = nil
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = fake(); return true end }
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "Journal")
    XN = ns.Journal.EXCLUDED[1]
    mkdata()
    _G.TorporSimGuildData = nil
    ns.ItemData = DATA
    return ns, ns.Journal, ns.GD.Data().inst
end
local function ids(rows) local t = {}; for _, r in ipairs(rows) do t[#t + 1] = r.id .. "@" .. r.boss end; return table.concat(t, ",") end

function T.test_finder_stats_and_resists_all_must_match()
    local _, J, insts = setup()
    local r = J.FindLoot(insts, { stats = { "int", "sta" } })
    assert(ids(r) == "1@Magmatus,1@Baron", "int AND sta (item 3 has no sta): " .. ids(r))
    r = J.FindLoot(insts, { resists = { "fire", "shadow" } })
    assert(ids(r) == "1@Magmatus,1@Baron", "fire AND shadow: " .. ids(r))
    r = J.FindLoot(insts, { stats = { "sta" }, resists = { "fire" } })
    assert(ids(r) == "1@Magmatus,1@Baron,2@Magmatus", "groups AND: " .. ids(r))
end

function T.test_finder_spellpower_and_healing_overlap()
    local _, J, insts = setup()
    local r = ids(J.FindLoot(insts, { stats = { "sp" } }))
    assert(r == "3@Magmatus,8@Baron", "spell power also matches school damage: " .. r)
    r = ids(J.FindLoot(insts, { stats = { "healing" } }))
    assert(r == "3@Magmatus,5@Baron", "healing also matches spell power: " .. r)
end

function T.test_finder_level_bands_and_up_to_your_level()
    local _, J, insts = setup()
    local r = ids(J.FindLoot(insts, { bands = { "1-20" } }))
    assert(r == "1@Magmatus,1@Baron,2@Magmatus,3@Magmatus", r)
    r = ids(J.FindLoot(insts, { bands = { "51-60" } }))
    assert(r == "8@Baron,5@Baron", "item 1 needs level 15: " .. r)
    r = ids(J.FindLoot(insts, { bands = { "21-30", "41-50" } }))
    assert(r == "", "no item in those bands: " .. r)
    r = ids(J.FindLoot(insts, { bands = { "mine" }, level = 18 }))
    assert(r == "1@Magmatus,1@Baron,2@Magmatus", "up to level 18 (item 3 needs 20): " .. r)
end

function T.test_finder_sorted_by_level_then_chance_and_never_excluded_raids()
    local _, J, insts = setup()
    local r = J.FindLoot(insts, { stats = { "sta" } })
    assert(ids(r) == "1@Magmatus,1@Baron,2@Magmatus,5@Baron", "level asc then chance desc: " .. ids(r))
    for _, row in ipairs(J.FindLoot(insts, {})) do assert(not J.Excluded(row.inst), "excluded raid listed") end
    for _, s in ipairs(J.Sources(6, insts)) do assert(not J.Excluded(s.text), s.text) end
    assert(#J.Sources(6, insts) == 0, "an item only an excluded raid drops has no source")
end

function T.test_finder_caps_50_and_counts_more()
    local _, J = setup()
    local big, data = { { n = "I", b = { { n = "B", l = {} } } } }, {}
    for i = 1, 80 do big[1].b[1].l[i] = { id = 100 + i, n = "Belt " .. i, s = "Waist" }; data[i] = (100 + i) .. ";waist;10;cloth;;sta=1;I - B (1.0%);" end
    _G.TorporSim.ItemData = data
    local rows, more = J.FindLoot(big, { stats = { "sta" } })
    assert(#rows == 50 and more == 30, #rows .. " " .. tostring(more))
end

function T.test_sources_reverse_lookup_boss_vendor_and_wishlist_jump()
    local ns, J, insts = setup()
    local s = J.Sources(1, insts)
    assert(#s == 2 and s[1].inst == "Hall of Thanes" and s[1].boss == "Magmatus" and s[1].p == 12 and s[1].kind == "boss", #s)
    assert(s[2].inst == "Stratholme", "likeliest first")
    local v = J.Sources(7, insts)
    assert(#v == 1 and v[1].kind == "vendor" and v[1].text == "Vendor: Smith (Ironforge)", tostring(v[1] and v[1].text))
    assert(#J.Sources(999, insts) == 0)
    local jf = ns.GD.state.jf
    assert(J.WishlistJump(1) == true and J.IsFav(1) and jf.fav == true and jf.q == "", "added to the wishlist and the favourites view is on")
    assert(J.WishlistJump(1, true) == true and J.IsFav(1), "jumping again keeps it listed")
end

function T.test_john_tools_registered_and_safe()
    local ns = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "journal.sources", "journal.wishlist_jump", "journal.find" }) do assert(TL.reg[n], n .. " not registered") end
    assert(TL.reg["journal.sources"].kind == "read" and TL.reg["journal.find"].kind == "read" and TL.reg["journal.wishlist_jump"].kind == "action")
    local ok, res = pcall(TL.reg["journal.sources"].run, { item = 1 })
    assert(ok and type(res) == "table" and res.n == 2, tostring(res))
end

function T.test_dungeons_page_applies_finder_filters_and_shows_more()
    local ns, J = setup()
    _G.UnitLevel = function() return 60 end
    local GD = ns.GD
    GD.state.jf = { stats = { "int", "sta" } }
    local m = GD.Model("dungeons")
    assert(#m.rows == 2 and m.rows[1].sub:find("Hall of Thanes - Magmatus", 1, true), #m.rows)
    assert(m.head:find("2 item%(s%)"), m.head)
    GD.state.jf = { bands = { "51-60" } }
    m = GD.Model("dungeons")
    assert(#m.rows == 2 and m.rows[1].name == "Fire Wand", tostring(m.rows[1] and m.rows[1].name))
    GD.state.jf = { resists = { "fire" } }
    m = GD.Model("dungeons")
    for _, r in ipairs(m.rows) do assert(not J.Excluded(r.sub)) end
    assert(J.FilterLabel({ stats = { "int", "sta" }, resists = { "fire" }, bands = { "1-20" } }) == "int+sta, fire res, 1-20")
end

function T.test_pick_cycle_adds_then_clears()
    local _, J = setup()
    local l = { "a", "b" }
    local c = J.PickNext(nil, l, false)
    assert(#c == 1 and c[1] == "a")
    c = J.PickNext(c, l, false); assert(#c == 2 and c[2] == "b", "AND group grows")
    assert(J.PickNext(c, l, false) == nil, "past the end clears")
    c = J.PickNext({ "a" }, l, true); assert(#c == 1 and c[1] == "b", "single-pick group (bands) replaces")
end

function T.test_favourites_filtered_before_the_cap_with_a_finder_pick()
    local ns, J = setup()
    local big, data = { { n = "I", b = { { n = "B", l = {} } } } }, {}
    for i = 1, 80 do big[1].b[1].l[i] = { id = 100 + i, n = "Belt " .. i, s = "Waist", p = 80 - i }; data[i] = (100 + i) .. ";waist;10;cloth;;sta=1;I - B (1.0%);" end
    ns.ItemData = data
    local rows, more = J.FindLoot(big, { stats = { "sta" }, ids = { [180] = true, [101] = true } })
    assert(#rows == 2 and more == 0, #rows .. " " .. tostring(more))
end

function T.test_find_tool_rejects_unknown_values()
    local ns = setup()
    local run = ns.Tools.reg["journal.find"].run
    assert(not pcall(run, { stat = "bogus" }) and not pcall(run, { resist = "sta" }) and not pcall(run, { band = "99-100" }), "unknown picks error")
    assert(pcall(run, { stat = "sta", resist = "fire", band = "mine" }))
end

return T
