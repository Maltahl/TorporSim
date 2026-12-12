-- Groups.lua (F376, spec tsm-ah-auctioning.md A1/A2; merged F288 posting floors + ask before a bad post): item group tree (one group
-- per item, base group, inheritance), named Auction/Shop/Snipe/Craft/Mail operations with price-string fields, the F288 import, the
-- under-min ask on the post path and John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...)
    Mock.reset()
    _G.print = function() end
    return Mock.load("Json", "Settings", "Tools", "PriceString", "Groups", ...)
end

function T.test_item_in_one_group()
    local G = load().Groups
    assert(G.Create("Herbs/Classic"))
    assert(G.Paths()[1] == "Herbs" and G.Paths()[2] == "Herbs/Classic", "parents are made too")
    assert(G.Add("Herbs", 2447))
    eq(G.GroupOf(2447), "Herbs")
    assert(G.Add("Herbs/Classic", 2447))
    eq(G.GroupOf(2447), "Herbs/Classic", "moving moves it")
    eq(#G.Items("Herbs"), 0, "no longer in the old group")
    eq(G.GroupOf(999), nil, "ungrouped = base group")
    G.Remove(2447)
    eq(G.GroupOf(2447), nil)
    eq(select(2, G.Add("Nope", 1)), "no such group")
    eq(select(2, G.Create("")), "empty name")
    eq(select(2, G.Create("a//b")), "empty name")
    assert(G.Create(" Ore / Mithril "), "spaces trimmed")
    assert(G.Exists("Ore/Mithril"))
end

function T.test_tree_order_and_delete()
    local G = load().Groups
    G.Create("Herbs/Classic"); G.Create("Herbs Two"); G.Create("Cloth")
    eq(table.concat(G.Paths(), ","), "Cloth,Herbs,Herbs/Classic,Herbs Two", "children right under their parent")
    G.Add("Herbs/Classic", 2447)
    G.Delete("Herbs")
    eq(table.concat(G.Paths(), ","), "Cloth,Herbs Two", "a group goes with its sub-groups")
    eq(G.GroupOf(2447), nil, "their items fall back to the base group")
end

function T.test_limits()
    local G = load().Groups
    G.MAX_GROUPS, G.MAX_ITEMS = 2, 3
    assert(G.Create("A")); assert(G.Create("B"))
    eq(select(2, G.Create("C")), "at most 2 groups")
    for i = 1, 3 do assert(G.Add("A", i)) end
    eq(select(2, G.Add("B", 4)), "at most 3 items")
    assert(G.Add("B", 1), "moving an item does not count twice")
end

function T.test_inherit_ops()
    local G = load().Groups
    G.Create("Herbs/Classic/Rare")
    assert(G.SaveOp("auction", "Herbs post", { min = "50% avg7" }))
    assert(G.SetOp("Herbs", "auction", "Herbs post"))
    local name, from = G.Op("Herbs/Classic/Rare", "auction")
    eq(name, "Herbs post"); eq(from, "Herbs", "inherited from the nearest parent that sets one")
    assert(G.SaveOp("auction", "Rare post", {}))
    G.SetOp("Herbs/Classic", "auction", "Rare post")
    name, from = G.Op("Herbs/Classic/Rare", "auction")
    eq(name, "Rare post"); eq(from, "Herbs/Classic")
    eq(G.Op("Herbs", "shop"), nil, "no shop operation anywhere")
    G.Add("Herbs/Classic/Rare", 13467)
    local op, n2, from2 = G.ItemOp(13467, "auction")
    eq(n2, "Rare post"); eq(from2, "Herbs/Classic"); eq(op.min, G.DEFAULTS.auction.min, "unset fields take the defaults")
    eq(G.ItemOp(1, "auction"), nil, "base group: no operation (never auctioned by default)")
    eq(G.InheritText("Herbs/Classic/Rare", "auction"), "inherited from Herbs/Classic")
    eq(select(2, G.SetOp("Herbs", "auction", "Missing")), "no such operation")
end

function T.test_ops_price_strings_and_used_by()
    local G = load().Groups
    eq(select(2, G.SaveOp("auction", "Bad", { min = "90% mvv" })), "min: unknown source 'mvv' at 5", "save refuses with field and position")
    eq(G.OpNames("auction")[1], nil, "nothing saved")
    eq(select(2, G.SaveOp("magic", "x", {})), "unknown kind")
    eq(select(2, G.SaveOp("auction", "", {})), "empty name")
    for _, k in ipairs(G.KINDS) do
        assert(G.SaveOp(k, "Def " .. k, {}), k)
        assert(G.OpValid(k, "Def " .. k), "every default price string compiles: " .. k)
    end
    assert(G.SaveOp("shop", "Mats", { max = "110% mv", restock = 20 }))
    eq(G.GetOp("shop", "Mats").restock, 20)
    eq(select(2, G.SaveOp("shop", "Mats", { restock = -1 })), "restock: not a number of 0 or more")
    eq(select(2, G.SaveOp("mail", "To bank", { keep = "x" })), "keep: not a number of 0 or more")
    G.Create("Cloth"); G.Create("Ore")
    G.SetOp("Cloth", "shop", "Mats"); G.SetOp("Ore", "shop", "Mats")
    eq(table.concat(G.UsedBy("shop", "Mats"), ","), "Cloth,Ore")
    -- a string broken outside a save (an old save, a source that went away): the operation is red and its items are skipped
    G.DB().ops.shop.Mats.max = "nosuch"
    local ok, why = G.OpValid("shop", "Mats")
    eq(ok, false); eq(why, "max: unknown source 'nosuch' at 1")
    G.Add("Cloth", 4306)
    local v, e = G.Price(4306, "shop", "max")
    eq(v, nil); eq(e, "price string invalid")
    G.DeleteOp("shop", "Mats")
    eq(G.Op("Cloth", "shop"), nil, "deleting an operation takes it off its groups")
end

function T.test_import_posting_floors()
    local ns = load()
    local G = ns.Groups
    G.DB(); _G.TorporSimDB.post = { [2589] = { floor = 300 }, [2592] = { floor = 1200, stack = 20 }, [4306] = { last = 900 }, [14047] = { floor = 50 } }
    G.Create("Cloth"); G.Add("Cloth", 14047)
    local n, skipped = G.ImportFloors()
    eq(n, 2, "items with a floor"); eq(skipped, 1, "already in another group: left where the player put it")
    eq(G.GroupOf(2589), "Posting"); eq(G.GroupOf(2592), "Posting"); eq(G.GroupOf(4306), nil, "no floor: not imported")
    eq(G.GroupOf(14047), "Cloth")
    eq(G.Op("Posting", "auction"), G.FLOOR_OP)
    eq(G.Price(2589, "auction", "min"), 300, "the floors are the min price (source 'floor')")
    eq(G.Price(2592, "auction", "min"), 1200)
    n = G.ImportFloors()
    eq(n, 0, "twice is a no-op")
    assert(ns.PriceString.Check("110% floor"), "floor is a price-string source")
end

function T.test_ask_before_a_bad_post()
    local ns = load()
    local G = ns.Groups
    G.Create("Herbs")
    G.SaveOp("auction", "Herbs post", { min = "2s" })
    G.SetOp("Herbs", "auction", "Herbs post")
    G.Add("Herbs", 2447)
    eq(G.UnderMin(2447, 250), nil, "at or over min: no ask")
    assert(G.UnderMin(2447, 150):find("under your min", 1, true), G.UnderMin(2447, 150))
    eq(G.UnderMin(999, 1), nil, "base group: never asks")
    G.SaveOp("auction", "Herbs post", { min = "avg7" }) -- no data: hold it, ask
    assert(G.UnderMin(2447, 150):find("no value", 1, true))
    -- the popup: its Yes (a hardware click) runs go(); no popup = no post
    local shown, went
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function(which) shown = which end
    G.SaveOp("auction", "Herbs post", { min = "2s" })
    eq(G.Confirm(2447, 300, nil, function() went = true end), false, "fine price: no ask")
    eq(G.Confirm(2447, 100, nil, function() went = true end), true, "asked")
    eq(shown, "TORPORSIM_UNDER_MIN"); eq(went, nil, "nothing posted before Yes")
    _G.StaticPopupDialogs[shown].OnAccept()
    eq(went, true, "Yes posts")
end

function T.test_sellall_asks_under_min()
    local ns = load("AuctionTools")
    local G = ns.Groups
    G.Create("Herbs"); G.SaveOp("auction", "P", { min = "2s" }); G.SetOp("Herbs", "auction", "P"); G.Add("Herbs", 2447)
    _G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
    local posted = 0
    _G.C_AuctionHouse = { PostItem = function() posted = posted + 1 end, PostCommodity = function() posted = posted + 1 end }
    ns.FindInBags = function() return 0, 1 end
    ns.PriceRule = nil
    ns.Market = { Coin = tostring }
    _G.StaticPopupDialogs = {}
    local shown
    _G.StaticPopup_Show = function(which) shown = which end
    local n, why = ns.AuctionTools.SellAll(2447, { price = 100 })
    eq(n, nil); assert(why and why:find("min", 1, true), tostring(why)); eq(posted, 0, "nothing posted before the ask")
    eq(shown, "TORPORSIM_UNDER_MIN")
    _G.StaticPopupDialogs[shown].OnAccept()
    eq(posted, 1, "Yes posts")
    ns.AuctionTools.SellAll(2447, { price = 300 })
    eq(posted, 2, "over min: no ask")
end

function T.test_john_tools()
    local ns = load()
    local TL = ns.Tools
    local r = TL.Call("groups.create", { path = "Herbs/Classic" })
    assert(r.ok, tostring(r.err))
    r = TL.Call("groups.add_item", { path = "Herbs/Classic", item = 2447 })
    assert(r.ok and r.r.ok, tostring(r.err or r.r.err))
    r = TL.Call("groups.save_op", { kind = "auction", name = "Herbs", field = "min", value = "90% mvv" })
    eq(r.r.ok, false); eq(r.r.err, "min: unknown source 'mvv' at 5")
    r = TL.Call("groups.save_op", { kind = "auction", name = "Herbs", field = "min", value = "50% avg7" })
    eq(r.r.ok, true)
    r = TL.Call("groups.set_op", { path = "Herbs", kind = "auction", name = "Herbs" })
    eq(r.r.ok, true)
    r = TL.Call("groups.item", { item = 2447 })
    eq(r.r.group, "Herbs/Classic"); eq(r.r.ops.auction.name, "Herbs"); eq(r.r.ops.auction.from, "Herbs")
    r = TL.Call("groups.list", {})
    eq(r.r[2].path, "Herbs/Classic"); eq(r.r[2].items, 1)
    r = TL.Call("groups.ops", { kind = "auction" })
    eq(r.r[1].name, "Herbs"); eq(r.r[1].used[1], "Herbs")
    r = TL.Call("groups.remove_item", { item = 2447 })
    eq(ns.Groups.GroupOf(2447), nil)
    r = TL.Call("groups.import_floors", {})
    assert(r.ok)
    for _, n in ipairs({ "groups.list", "groups.item", "groups.ops" }) do eq(TL.reg[n].kind, "read", n) end
    for _, n in ipairs({ "groups.create", "groups.add_item", "groups.remove_item", "groups.save_op", "groups.set_op", "groups.import_floors" }) do eq(TL.reg[n].kind, "action", n) end
end

function T.test_sell_row_asks_under_min_once_per_price()
    local ns = load("AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell")
    local G, S = ns.Groups, ns.Sell
    G.Create("Herbs"); G.SaveOp("auction", "P", { min = "2s" }); G.SetOp("Herbs", "auction", "P"); G.Add("Herbs", 2447)
    _G.StaticPopupDialogs = {}
    local shown, went = 0, 0
    _G.StaticPopup_Show = function() shown = shown + 1 end
    local r = { id = 2447, price = 100 }
    eq(S.AskMin(r, function() went = went + 1 end), true, "under min: asks")
    eq(went, 0)
    _G.StaticPopupDialogs.TORPORSIM_UNDER_MIN.OnAccept()
    eq(went, 1, "Yes lists the row")
    eq(S.AskMin(r, function() end), false, "the same price is not asked twice")
    r.price = 90
    eq(S.AskMin(r, function() end), true, "a new price under min asks again")
    eq(S.AskMin({ id = 2447, price = 500 }, function() end), false, "over min: no ask")
end

function T.test_tree_window_stays_in_the_page()
    local G = load().Groups
    eq(G.TreeTop(40, 0, 18), 0)
    eq(G.TreeTop(40, 30, 18), 22, "never scrolls past the last row")
    eq(G.TreeTop(40, -3, 18), 0)
    eq(G.TreeTop(5, 4, 18), 0, "all fit: no offset")
end

return T
