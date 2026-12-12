-- SearchString.lua (F375, spec tsm-ah-shopping.md S1/S2/S3; merged F092): the '/' filter grammar, ';' multi-search, per-row
-- post-filters (exact name, item level, max price string, stats, upgrade), variant grouping, recent 30 strings, account-wide saved
-- searches (rename, reorder, import/export text), the vendor search box filter and John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...)
    Mock.reset()
    _G.print = function() end
    return Mock.load("Json", "Settings", "Tools", "PriceString", ...)
end
local CATS = {
    { name = "Weapons", filters = { { classID = 2 } }, subCategories = { { name = "One-Handed Axes", filters = { { classID = 2, subClassID = 0 } } } } },
    { name = "Armor", filters = { { classID = 4 } }, subCategories = { { name = "Cloth", filters = { { classID = 4, subClassID = 1 } } },
        { name = "Plate", filters = { { classID = 4, subClassID = 4 } } } } },
}

function T.test_parse_parts()
    local SS = load("SearchString").SearchString
    local l = assert(SS.Parse("Linen/10-20/ilvl 50-60/uncommon/usable/armor/cloth/max 5g20s/qty 20/upgrade/stat agi", CATS))
    eq(#l, 1); local s = l[1]
    eq(s.text, "linen"); eq(s.exact, nil); eq(s.minLevel, 10); eq(s.maxLevel, 20); eq(s.minIlvl, 50); eq(s.maxIlvl, 60)
    eq(s.quality, 2, "uncommon = 2"); eq(s.usable, true); eq(s.filters[1].subClassID, 1, "armor > cloth"); eq(s.catName, "Cloth")
    eq(s.max, "5g20s"); eq(s.qty, 20); eq(s.upgrade, true); eq(s.stats[1], "ITEM_MOD_AGILITY_SHORT")
    s = SS.Parse("=Linen Cloth/lvl 5-10/q4/weapon/one-handed axes", CATS)[1]
    eq(s.text, "linen cloth"); eq(s.exact, true); eq(s.minLevel, 5); eq(s.quality, 4); eq(s.catName, "One-Handed Axes")
    s = SS.Parse("/armor", CATS)[1]; eq(s.text, ""); eq(s.catName, "Armor", "empty name, a top category")
    s = SS.Parse("/ilvl 40", CATS)[1]; eq(s.minIlvl, 40); eq(s.maxIlvl, nil)
end

function T.test_unknown_part_blocks()
    local SS = load("SearchString").SearchString
    local l, e = SS.Parse("linen/xyz", CATS); eq(l, nil); eq(e, "unknown filter: xyz")
    l, e = SS.Parse("linen/max 5q", CATS); eq(l, nil); assert(e:find("^bad price"), e)
    l, e = SS.Parse("linen/stat luck", CATS); eq(l, nil); eq(e, "unknown stat: luck")
    l, e = SS.Parse("linen/20-10", CATS); eq(l, nil); eq(e, "bad range: 20-10")
    -- no category tree yet (AH never opened): a word may still be a category, resolved later
    l = assert(SS.Parse("/armor/cloth", nil)); eq(l[1].catPath[1], "armor"); eq(l[1].catPath[2], "cloth"); eq(l[1].filters, nil)
    eq(SS.Resolve(l[1], CATS).catName, "Cloth", "resolves once the tree is known")
    local _, e2 = SS.Resolve(SS.Parse("/zzz", nil)[1], CATS); eq(e2, "unknown filter: zzz")
end

function T.test_multi_search_merge()
    local SS = load("SearchString").SearchString
    local l = assert(SS.Parse("linen; wool cloth /common ;", CATS))
    eq(#l, 2, "empty searches dropped"); eq(l[1].raw, "linen"); eq(l[2].text, "wool cloth"); eq(l[2].quality, 1)
    local acc = SS.Merge(nil, { { id = 1, min = 50, key = { itemID = 1 } }, { id = 2, min = 9, key = { itemID = 2 } } })
    acc = SS.Merge(acc, { { id = 1, min = 40, key = { itemID = 1 } }, { id = 3, min = 7, key = { itemID = 3 } } })
    eq(#acc.list, 3, "each item once"); eq(acc.by[1].min, 40, "at its cheapest")
end

function T.test_variants_grouped_per_row()
    local SS = load("SearchString").SearchString
    local acc = SS.Merge(nil, {
        { id = 7, min = 900, level = 30, key = { itemID = 7, itemLevel = 30 } },
        { id = 7, min = 500, level = 28, key = { itemID = 7, itemLevel = 28, itemSuffix = 5 } },
        { id = 7, min = 700, level = 31, key = { itemID = 7, itemLevel = 31 } } })
    eq(#acc.list, 1); local r = acc.list[1]
    eq(r.min, 500, "the cheapest variant shows"); eq(#r.variants, 3); eq(r.variants[1].min, 500, "cheapest first"); eq(r.key.itemSuffix, 5)
    -- the same key twice (a second page) is no new variant
    SS.Merge(acc, { { id = 7, min = 500, level = 28, key = { itemID = 7, itemLevel = 28, itemSuffix = 5 } } })
    eq(#acc.list[1].variants, 3)
end

function T.test_price_part_string()
    local ns = load("SearchString")
    local SS = ns.SearchString
    local s = SS.Parse("/max 90% mv", CATS)[1]
    eq(s.max, "90% mv")
    local o = { price = function(text, id) assert(text == "90% mv"); return id == 1 and 1000 or nil end }
    eq(SS.Keep({ id = 1, min = 900 }, s, o), true, "under 90% of 10s")
    eq(SS.Keep({ id = 1, min = 1001 }, s, o), false, "above max")
    eq(SS.Keep({ id = 2, min = 1 }, s, o), false, "no value: never under max")
    s = SS.Parse("/max 75s", CATS)[1]
    eq(SS.Keep({ id = 9, min = 7500 }, s, { price = function(t, id) return ns.PriceString.Value(t, id) end }), true, "plain money")
end

function T.test_post_filters_exact_ilvl_stats_upgrade()
    local SS = load("SearchString").SearchString
    local info = { [1] = { name = "Linen Cloth", ilvl = 5, req = 0 }, [2] = { name = "Linen Bag", ilvl = 10, req = 5 } }
    local o = { info = function(id) local x = info[id]; return x.name, x.ilvl, x.req end,
        stats = function(id) return id == 2 and { ITEM_MOD_AGILITY_SHORT = 3 } or {} end }
    local function keep(str, row) return SS.Keep(row, SS.Parse(str, CATS)[1], o) end
    eq(keep("=linen cloth", { id = 1, name = "Linen Cloth" }), true); eq(keep("=linen", { id = 1, name = "Linen Cloth" }), false, "exact only")
    eq(keep("/ilvl 8-12", { id = 2, level = 0 }), true, "item level from item info"); eq(keep("/ilvl 8-12", { id = 1, level = 0 }), false)
    eq(keep("/1-4", { id = 2 }), false, "required level post-filter (offline)")
    eq(keep("/stat agi", { id = 2 }), true); eq(keep("/stat agi", { id = 1 }), false)
    eq(keep("/upgrade", { id = 1, ep = 4 }), true); eq(keep("/upgrade", { id = 1 }), false)
end

function T.test_recent_dedupe_cap()
    local ns = load("SearchString")
    local SS = ns.SearchString
    for i = 1, 35 do SS.Remember("s" .. i) end
    SS.Remember("s20")
    local r = SS.Recent()
    eq(#r, 30, "the last 30"); eq(r[1], "s20", "a repeat moves to the top"); eq(r[2], "s35")
    for _, x in ipairs(r) do assert(x ~= "s1", "oldest dropped") end
end

function T.test_saved_order_rename()
    local ns = load("SearchString")
    local SS = ns.SearchString
    assert(SS.Save("Cloth", "linen;wool")); assert(SS.Save("Herbs", "/trade goods/herb"))
    assert(SS.Save("Axe", "/weapon/one-handed axes/max 5g"))
    eq(select(2, SS.Save("Bad", "x/max 5q")) ~= nil, true, "a bad price refuses the save")
    eq(SS.Saved()[1].name, "Cloth")
    SS.Move(3, -1); eq(SS.Saved()[2].name, "Axe", "moved up"); SS.Move(1, -1); eq(SS.Saved()[1].name, "Cloth", "top stays")
    SS.Rename(2, "Axes: cheap"); eq(SS.Saved()[2].name, "Axes cheap", "no colon in names (export format)")
    SS.Save("Cloth", "linen"); eq(#SS.Saved(), 3, "same name replaces"); eq(SS.Saved()[1].text, "linen")
    SS.Remove(1); eq(SS.Saved()[1].name, "Axes cheap")
    eq(_G.TorporSimDB.ahSearches ~= nil, true, "per account")
    eq(SS.Save("long", ("a"):rep(301)), nil, "text capped (SavedVariables bounded)")
    for i = 1, 120 do SS.Save("n" .. i, "x" .. i) end
    eq(#SS.Saved(), SS.SAVED_MAX, "at most 100")
end

function T.test_import_export_text()
    local SS = load("SearchString").SearchString
    SS.Save("Cloth", "linen;wool"); SS.Save("Axe", "/weapon/max 5g")
    local txt = SS.Export()
    eq(txt, "Cloth: linen;wool\nAxe: /weapon/max 5g")
    SS.Remove(1); SS.Remove(1)
    local n, errs = SS.Import(txt .. "\n\n  just text  \nBroken: x/max 5q")
    eq(n, 3, "two named, one bare line"); eq(#errs, 1); eq(SS.Saved()[3].name, "just text"); eq(SS.Saved()[3].text, "just text")
end

function T.test_search_all_once_per_item()
    local SS = load("SearchString").SearchString
    SS.Save("A", "linen;wool"); SS.Save("B", "linen/common")
    table.insert(SS.Saved(), { name = "C", text = "/max 5q2" }) -- stored before a rule change: skipped with a note
    local all, errs = SS.AllSearches(nil, CATS)
    eq(#all, 3, "every search of every saved line"); eq(#errs, 1)
    local some = SS.AllSearches({ [2] = true }, CATS); eq(#some, 1, "only the ticked")
    -- merged as one list: each item once, at its cheapest (Merge)
    local acc = SS.Merge(nil, { { id = 1, min = 9, key = { itemID = 1 } } }); SS.Merge(acc, { { id = 1, min = 8, key = { itemID = 1 } } })
    eq(#acc.list, 1); eq(acc.list[1].min, 8)
end

function T.test_vendor_search_matches()
    local SS = load("SearchString").SearchString
    local items = { { name = "Simple Flour", price = 25, q = 1 }, { name = "Mild Spices", price = 10, q = 1 }, { name = "Fine Thread", price = 100, q = 1, usable = false } }
    local function names(str) local out = {}; for i, it in ipairs(items) do if SS.VendorKeep(it, SS.Parse(str, nil)[1]) then out[#out + 1] = i end end return table.concat(out, ",") end
    eq(names("flour"), "1"); eq(names("/max 20c"), "2"); eq(names("i/max 50c"), "1,2"); eq(names("=mild spices"), "2"); eq(names("/usable"), "1,2")
end

function T.test_john_tools()
    local ns = load("SearchString")
    local TL = ns.Tools
    for _, n in ipairs({ "ahsearch.check", "ahsearch.recent", "ahsearch.saved", "ahsearch.save", "ahsearch.run", "ahsearch.run_saved" }) do assert(TL.reg[n], n) end
    eq(TL.reg["ahsearch.check"].kind, "read"); eq(TL.reg["ahsearch.save"].kind, "action")
    local r = TL.Call("ahsearch.check", { text = "linen/xyz" }).r; eq(r.ok, false); assert(r.err:find("^unknown filter: xyz"), r.err)
    _G.AuctionCategories = CATS
    r = TL.Call("ahsearch.check", { text = "linen/armor/cloth; wool" }).r; eq(r.ok, true); eq(r.n, 2)
    _G.AuctionCategories = nil
    TL.Call("ahsearch.save", { name = "Cloth", text = "linen" })
    eq(TL.Call("ahsearch.saved", {}).r[1].name, "Cloth")
end

return T
