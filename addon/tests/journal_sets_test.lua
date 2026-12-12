-- Journal item sets browser (JournalSets.lua; spec naowh-journal-deltas.md D, inventory F229): the journal's "Item sets" sub-nav on the shipped
-- ns.ItemSets + ns.ItemData tables: kind, owned / total, where each piece drops, bonuses (when the armory pack has them), wishlist, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function ITEMS(X)
    local E1, E2 = X[1], X[#X - 1] -- excluded raids, taken from the list under test
    return {
    "100;head;40;plate;;sta=5;Scholomance - Darkmaster Gandling;", "101;chest;40;plate;;sta=7;Scholomance - Kirtonos (+2 more);", "102;legs;40;plate;;sta=6;Scholomance - Doctor Theolen Krastinov;",
    "200;head;60;cloth;;int=9;PvP: Rank 10;", "201;hands;60;cloth;;int=8;PvP: Rank 10;",
    "300;head;60;mail;;sta=9;" .. E1 .. " - Lucifron;", "301;chest;60;mail;;sta=9;Quest: Tier token (lvl 60);",
    "400;feet;30;leather;;agi=3;Crafted: Leatherworking;", "401;waist;30;leather;;agi=3;Crafted: Leatherworking;",
    "500;head;60;cloth;;int=9;Hyjal Summit - Bandalar;", "501;chest;60;cloth;;int=9;Quest: Cryptstalker Tunic (lvl 60);",
    "600;head;60;cloth;;int=9;" .. E2 .. " - Kurinnaxx;",
        "700;head;60;cloth;;int=9;Scholomance - Rattlegore / " .. E1 .. " - Garr;", "701;chest;60;cloth;;int=9;Scholomance - Kirtonos;", "702;legs;60;cloth;;int=9;" .. E2 .. " - Buru;",
        "702;legs;60;cloth;;int=9;Scholomance - Jandice;",
    }
end
local SETS = {
    [1] = "Dungeon Plate;100,101,102", [2] = "Warlord Cloth;200,201", [3] = "Fire Mail;300,301", [4] = "Hide Set;400,401",
    [5] = "Plague Cloth;500,501", [6] = "Sand Cloth;600", [7] = "Unsourced;999,998", [8] = "Mixed Boss;700,701", [9] = "Second Line;701,702",
}

local function setup(over)
    over = over or {}
    Mock.reset()
    _G.TorporSimGuildData = nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "QuestGraph", "JournalArt", "Journal", "JournalSets")
    rawset(ns, "ItemData", ITEMS(ns.JournalSets.EXCLUDED_RAIDS)); rawset(ns, "ItemSets", SETS)
    local own = over.own or { [100] = true, [102] = true, [200] = true }
    ns.OwnedItems = function() return own end
    return ns, ns.JournalSets
end
local function names(list) local t = {}; for _, r in ipairs(list) do t[#t + 1] = r.name end; return table.concat(t, ",") end

function T.test_sets_list_counts_owned_and_filters_excluded_raids()
    local ns, S = setup()
    local l = S.List({})
    -- Fire Mail and Sand Cloth (pieces from excluded raids) are left out; the unsourced set stays with what the table knows
    eq(names(l), "Dungeon Plate,Hide Set,Plague Cloth,Unsourced,Warlord Cloth", names(l))
    local by = {}
    for _, r in ipairs(l) do by[r.name] = r end
    eq(by["Dungeon Plate"].have, 2); eq(by["Dungeon Plate"].total, 3)
    eq(by["Warlord Cloth"].have, 1)
    eq(by["Unsourced"].total, 2, "pieces count even when the item table lacks them")
end

function T.test_sets_exclusion_checks_every_source_of_a_piece()
    local ns, S = setup()
    for _, r in ipairs(S.List({})) do
        assert(r.name ~= "Mixed Boss", "second boss of an 'A / B' source is an excluded raid")
        assert(r.name ~= "Second Line", "a second item line of the same piece names an excluded raid")
    end
    eq(S.Detail(8), nil); eq(S.Detail(9), nil)
end

function T.test_sets_kind_and_pick_filters()
    local ns, S = setup()
    local by = {}
    for _, r in ipairs(S.List({})) do by[r.name] = r.kind end
    eq(by["Dungeon Plate"], "dungeon"); eq(by["Warlord Cloth"], "pvp"); eq(by["Hide Set"], "crafted")
    eq(by["Plague Cloth"], "raid", "a raid piece wins over its quest token"); eq(by["Unsourced"], "other")
    eq(names(S.List({ kind = "pvp" })), "Warlord Cloth")
    eq(names(S.List({ started = true })), "Dungeon Plate,Warlord Cloth", "started = at least one piece")
    eq(names(S.List({ q = "plate" })), "Dungeon Plate")
    local k = S.Kinds()
    eq(k[1], "dungeon", "a kind with no set gets no pick"); for _, x in ipairs(k) do assert(x ~= "world", x) end
end

function T.test_sets_detail_pieces_sources_and_owned()
    local ns, S = setup()
    local d = S.Detail(1)
    eq(d.name, "Dungeon Plate"); eq(d.have, 2); eq(#d.pieces, 3)
    local p = d.pieces[2]
    eq(p.id, 101); eq(p.slot, "chest"); eq(p.owned, false); eq(p.inst, "Scholomance"); eq(p.boss, "Kirtonos")
    eq(p.place, "Scholomance - Kirtonos (+2 more)")
    eq(d.pieces[1].owned, true)
    eq(S.Detail(4).pieces[1].inst, nil, "crafted piece has no instance to jump to")
    eq(S.Detail(3), nil, "excluded set")
end

function T.test_sets_bonus_lit_by_owned_count_from_armory_pack()
    local ns, S = setup({ own = { [100] = true, [101] = true } })
    ns.Armory = { Data = function() return { sets = { { id = 1, n = "Dungeon Plate", b = { { 2, "+10 armor" }, { 3, "+20 armor" } } } } } end }
    local d = S.Detail(1)
    eq(#d.bonuses, 2); eq(d.bonuses[1].on, true); eq(d.bonuses[2].on, false)
    ns.Armory = nil
    eq(#S.Detail(1).bonuses, 0, "no bonus data shipped: none invented")
end

function T.test_sets_wishlist_marks_and_filter()
    local ns, S = setup()
    ns.Journal.ToggleFav(101)
    local d = S.Detail(1)
    eq(d.pieces[2].fav, true); eq(d.wished, 1)
    eq(names(S.List({ wished = true })), "Dungeon Plate")
    S.ToggleFav(101)
    eq(#S.List({ wished = true }), 0)
end

function T.test_sets_john_tools_names_and_counts_only()
    local ns, S = setup()
    local r = ns.Tools.Call("sets.list", { q = "cloth" })
    assert(r.ok, tostring(r.err))
    eq(r.r.n, 2, "Plague and Warlord cloth (Sand is excluded)")
    for _, e in ipairs(r.r.sets) do
        for k in pairs(e) do assert(k == "n" or k == "h" or k == "t", "only name and counts: " .. k) end
    end
    assert(#ns.Json.encode(r.r) <= ns.Tools.RESULT_MAX * 2, "small")
    eq(ns.Tools.reg["sets.list"].kind, "read"); eq(ns.Tools.reg["sets.open"].kind, "action")
    assert(ns.Tools.Call("sets.open", { name = "Dungeon Plate" }).ok)
    eq(ns.GD.state.jv and ns.GD.state.jv.sets and ns.GD.state.jv.sets.sel, 1, "open selects the set")
end

function T.test_sets_pieces_carry_item_ids_for_icons()
    local ns, S = setup()
    _G.GetItemIcon = function(id) return "Interface\\Icons\\i" .. id end
    local pic = S.Detail(1).pieces[1]
    eq(pic.icon, "Interface\\Icons\\i100")
    _G.GetItemIcon = nil
    eq(S.Detail(1).pieces[1].icon, nil, "no client icon: nil, never a made-up path")
end

return T
