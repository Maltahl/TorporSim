-- F067: cross-alt craftable counts, reverse sub-craft tree, crafter names (Craft.lua dock + John tools).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load(...) Mock.reset(); _G.TorporSimCharDB = nil; _G.TorporSimDB = nil; return Mock.load(...) end

-- Gauntlets (4 bars + 1 leather) <- Bronze Bar (2 copper + 2 tin -> 2); Helm uses Gauntlets (no, uses bars)
local RECS = {
    { s = 100, i = 2841, n = "Bronze Bar", r = { 2840, 2, 3576, 2 }, m = 2 },
    { s = 200, i = 7000, n = "Gauntlets", r = { 2841, 4, 2318, 1 } },
    { s = 210, i = 7010, n = "Helm", r = { 2841, 6 } },
    { s = 300, i = 7100, n = "Set", r = { 7000, 1, 7010, 1 } },
}

function T.test_alt_counts_per_holder()
    local C = load("Craft").Craft
    local holders = {
        { name = "Smithy", items = { { 2841, 9 }, { 2318, 5 } } },
        { name = "Banky", items = { { 2841, 3 } } },
        { name = "Mule", items = { { 2318, 2 } } },
    }
    local out = C.AltCounts(RECS[2], holders)
    eq(#out, 1, "only holders with at least one craft"); eq(out[1].name, "Smithy"); eq(out[1].n, 2, "9 bars / 4")
    eq(C.AltCounts(RECS[2], holders, true)[1].n, 2)
    eq(C.AltCounts(RECS[2], {}) and #C.AltCounts(RECS[2], {}), 0)
end

function T.test_reverse_tree_what_uses_this()
    local C = load("Craft").Craft
    local t = C.Reverse(2841, RECS, 3)
    eq(#t, 3, "gauntlets, then the set, then helm"); eq(t[1].name, "Gauntlets"); eq(t[1].depth, 1)
    local deep = C.Reverse(2840, RECS, 4) -- copper -> bar -> gauntlets/helm -> set
    local names = {}
    for _, e in ipairs(deep) do names[#names + 1] = e.depth .. e.name end
    eq(table.concat(names, ","), "1Bronze Bar,2Gauntlets,3Set,2Helm", "depth first, in data order, each once")
    -- loops end
    local loop = { { s = 1, i = 10, n = "A", r = { 11, 1 } }, { s = 2, i = 11, n = "B", r = { 10, 1 } } }
    assert(#C.Reverse(10, loop, 9) <= 2, "cycle guard")
end

function T.test_crafter_label_same_realm_and_faction()
    local C = load("Craft").Craft
    local me = { realm = "Furyvein", faction = "Alliance" }
    local alts = { [7000] = "Smithy" }
    eq(C.CrafterLabel(7000, alts, {}, me), "Smithy", "an alt first")
    local guild = { [7001] = { { name = "Bob", realm = "Furyvein", faction = "Alliance" }, { name = "Ork", realm = "Furyvein", faction = "Horde" },
        { name = "Far", realm = "Other", faction = "Alliance" } } }
    eq(C.CrafterLabel(7001, alts, guild, me), "Bob", "same realm and faction only")
    eq(C.CrafterLabel(7002, alts, guild, me), nil)
    eq(C.CrafterLabel(7000, { [7000] = "" }, {}, me), nil, "me: not a source")
end

function T.test_dock_line_and_tools_keep_alt_names_local()
    local ns = load("Craft", "Tools")
    ns.Craft.RegisterTools()
    local names = {}
    for _, t in ipairs(ns.Tools.List()) do names[t.name] = t end
    assert(names["craft.alt_counts"] and names["craft.alt_counts"].kind == "read", "tool")
    assert(names["craft.uses"] and names["craft.uses"].kind == "read", "tool")
    local r = ns.Tools.Call("craft.alt_counts", { spell = 200 })
    assert(r.ok, tostring(r.err)); eq(r.r.alts, 0, "no data, no alts")
    local line = ns.Craft.CountsLine({ { name = "Smithy", n = 2 }, { name = "Banky", n = 1 } })
    eq(line, "Smithy 2, Banky 1")
    eq(ns.Craft.CountsLine({}), nil)
    eq(ns.Craft.CountsLine({ { name = "A", n = 1 }, { name = "B", n = 1 }, { name = "C", n = 1 }, { name = "D", n = 1 } }), "A 1, B 1, C 1 +1")
end


local function chars(ns)
    ns.Chars = { Rows = function() return {
        { key = "Smithy-Furyvein", e = { name = "Smithy", realm = "Furyvein", faction = "Alliance", bags = { { 2841, 9 }, { 2318, 5 } } } },
        { key = "Unread-Furyvein", e = { name = "Unread", realm = "Furyvein", faction = "Alliance", bags = { { 2841, 9 }, { 2318, 5 } } } },
        { key = "Orc-Furyvein", e = { name = "Orc", realm = "Furyvein", faction = "Horde", bags = { { 2841, 9 }, { 2318, 5 } } } },
        { key = "Far-Other", e = { name = "Far", realm = "Other", faction = "Alliance", bags = { { 2841, 9 }, { 2318, 5 } } } },
        { key = "Me-Furyvein", e = { name = "Me", realm = "Furyvein", faction = "Alliance", bags = { { 2841, 99 }, { 2318, 99 } } } },
    } end, Items = function(e, w) return e[w] end, DisplayName = function(e) return e.name, e.name end }
    _G.TorporSimDB = { craftAlts = {
        ["Smithy-Furyvein"] = { name = "Smithy", profs = { Blacksmithing = { recipes = { { spellId = 200 } } } } },
        ["Orc-Furyvein"] = { name = "Orc", profs = { Blacksmithing = { recipes = { { spellId = 200 } } } } },
        ["Far-Other"] = { name = "Far", profs = { Blacksmithing = { recipes = { { spellId = 200 } } } } },
        ["Unread-Furyvein"] = { name = "Unread", profs = { Blacksmithing = { recipes = {} } } },
    } }
end

function T.test_holders_know_the_recipe_same_realm_and_faction()
    local ns = load("Craft"); local C = ns.Craft
    chars(ns)
    local me = { realm = "Furyvein", faction = "Alliance" }
    local h = C.Holders("Me-Furyvein", RECS[2], me)
    eq(#h, 1, "only Smithy: knows it, same realm and faction, not me"); eq(h[1].name, "Smithy")
    eq(#C.Holders("Me-Furyvein", RECS[1], me), 0, "nobody knows the bar recipe")
end

function T.test_tools_and_dock_text_with_data()
    local ns = load("Craft", "Tools"); local C = ns.Craft
    chars(ns)
    ns.CharKey = function() return "Me-Furyvein" end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetRealmName = function() return "Furyvein" end
    ns.Crafts = { Data = function() return { profs = { Blacksmithing = { recipes = RECS } } } end }
    C.RegisterTools()
    local r = ns.Tools.Call("craft.alt_counts", { spell = 200 })
    assert(r.ok, tostring(r.err)); eq(r.r.alts, 1); eq(r.r.total, 2, "Smithy 2, me 0")
    local u = ns.Tools.Call("craft.uses", { item = 2841 })
    assert(u.ok, tostring(u.err)); eq(u.r.n, 3); eq(u.r.list[1].name, "Gauntlets")
    eq(C.DockLine(RECS[2]), "Alts can craft: Smithy 2")
    eq(C.DockLine(RECS[1]), nil)
end

return T
