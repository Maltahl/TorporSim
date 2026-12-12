-- F361 who can craft X, own alts only (clean-room spec wow-forever-cleanroom/specs/alts-views.md 4.5 and section 7):
-- "Can craft" / "Could learn" on recipe and crafted-item tooltips (Tooltip.lua provider) and in the Craft dock; John gets counts only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function texts(lines) local o = {}; for i, l in ipairs(lines) do o[i] = plain(l[1]) end; return o end

-- Mithril Spurs-like data: recipe spell 9964 makes item 7969, taught by recipe item 7975, needs 245 Blacksmithing
local DATA = { craft = { profs = {
    Blacksmithing = { recipes = { { s = 9964, i = 7969, n = "Mithril Spurs", req = 245, ri = 7975 }, { s = 2660, i = 2862, n = "Rough Sharpening Stone", req = 1 } } },
    Alchemy = { recipes = { { s = 3171, i = 3390, n = "Elixir of Lesser Agility", req = 140 } } },
} } }
local function bs(skill, ...) return { skill = skill, max = 300, recipes = { ... } } end

-- logged in as Torpor (no Blacksmithing); alts: Ann knows the spurs (275), Bob has BS 240 without it, Cid has BS 260 without it,
-- Dan knows it but is hidden, Eve has Alchemy only
local function setup()
    Mock.reset()
    _G.time = function() return 2000000000 end
    _G.InCombatLockdown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.GameTooltip, _G.ItemRefTooltip, _G.TooltipDataProcessor = nil, nil, nil
    _G.TorporSimDB = { settings = {} }
    _G.TorporSimCharDB = { professions = { Alchemy = { skill = 150, max = 225, recipes = { { spellId = 3171, itemId = 3390 } } } } }
    local ns = Mock.load("Json", "Settings", "Export", "Chars", "Tooltip", "Tools", "Crafts", "Craft")
    ns.CharKey = function() return "Torpor-Realm" end
    ns.GD = { Data = function() return DATA end }
    _G.TorporSimDB.chars = {
        ["Torpor-Realm"] = { name = "Torpor", realm = "Realm" },
        ["Ann Smith-Realm"] = { name = "Ann", surname = "Smith", realm = "Realm" },
        ["Bob-Realm"] = { name = "Bob", realm = "Realm", profs = { { "Blacksmithing", 240, 300 } } },
        ["Cid-Realm"] = { name = "Cid", realm = "Realm" },
        ["Dan-Realm"] = { name = "Dan", realm = "Realm", hidden = true },
        ["Eve-Realm"] = { name = "Eve", realm = "Realm" },
    }
    _G.TorporSimDB.craftAlts = {
        ["Torpor-Realm"] = { name = "Torpor", profs = _G.TorporSimCharDB.professions },
        ["Ann Smith-Realm"] = { name = "Ann", profs = { Blacksmithing = bs(275, { spellId = 9964, itemId = 7969 }) } },
        ["Bob-Realm"] = { name = "Bob", profs = { Blacksmithing = bs(230, { spellId = 2660, itemId = 2862 }) } },
        ["Cid-Realm"] = { name = "Cid", profs = { Blacksmithing = bs(260, { spellId = 2660 }) } },
        ["Dan-Realm"] = { name = "Dan", profs = { Blacksmithing = bs(300, { spellId = 9964 }) } },
        ["Eve-Realm"] = { name = "Eve", profs = { Alchemy = bs(100) } },
    }
    return ns
end

function T.test_who_can_craft_lists_known_recipe_alts()
    local ns = setup()
    local w = ns.Crafts.WhoCanCraft(7969)
    eq(#w.can, 1, "Ann only (Dan is hidden)")
    eq(w.can[1].name, "Ann Smith"); eq(w.can[1].skill, 275)
    eq(w.prof, "Blacksmithing"); eq(w.req, 245)
    -- the recipe item finds the same recipe
    eq(ns.Crafts.WhoCanCraft(7975).can[1].name, "Ann Smith", "recipe item")
    -- known by item id when the spell id is missing in the scan
    _G.TorporSimDB.craftAlts["Ann Smith-Realm"].profs.Blacksmithing.recipes = { { itemId = 7969 } }
    eq(#ns.Crafts.WhoCanCraft(7969).can, 1, "by item id")
    -- you, first, from your own (per character) scan
    local a = ns.Crafts.WhoCanCraft(3390)
    eq(a.can[1].name, "you"); eq(a.can[1].me, true); eq(a.can[1].skill, 150)
    eq(ns.Crafts.WhoCanCraft(1234), nil, "not a crafted item: nothing")
end

function T.test_could_learn_needs_skill()
    local ns = setup()
    local w = ns.Crafts.WhoCanCraft(7969)
    eq(#w.learn, 2, "Bob and Cid have Blacksmithing without the recipe; Eve has no Blacksmithing")
    eq(w.learn[1].name, "Cid"); eq(w.learn[1].skill, 260); eq(w.learn[1].ready, true, "260 >= 245: ready first")
    eq(w.learn[2].name, "Bob"); eq(w.learn[2].skill, 240, "the newer login rank (chars.profs) beats the older scan"); eq(w.learn[2].ready, false)
    -- an alt whose recipes were never scanned is not guessed at
    _G.TorporSimDB.craftAlts["Cid-Realm"] = nil
    eq(#ns.Crafts.WhoCanCraft(7969).learn, 1, "no scan, no claim")
end

function T.test_hidden_alt_never_counted()
    local ns = setup()
    _G.TorporSimDB.settings.hiddenAlts = { ["Ann Smith-Realm"] = true }
    eq(#ns.Crafts.WhoCanCraft(7969).can, 0, "settings.hiddenAlts")
end

function T.test_tooltip_lines()
    local ns = setup()
    local P = ns.Tooltip.providers.craft
    local full = texts(P(7969, true))
    eq(full[1], "Can craft: Ann Smith (275)")
    eq(full[2], "Could learn: Cid (260), Bob (240/245)")
    -- compact: one line; on a crafted item it is detail (weight 3), on a recipe item it is actionable (weight 1)
    local c = P(7969, false)
    eq(#c, 1); eq(plain(c[1][1]), "Can craft: Ann Smith (275)"); eq(c[1][5], 3)
    local r = P(7975, false)
    eq(#r, 1); eq(r[1][5], 1)
    eq(plain(r[1][1]), "Could learn: Cid (260), Bob (240/245)", "a recipe item: who could learn it (F059 already says who knows it)")
    eq(#P(1234, true), 0)
    local ok = false
    for _, n in ipairs(ns.Tooltip.ORDER) do if n == "craft" then ok = true end end
    assert(ok, "craft in Tooltip.ORDER")
end

function T.test_tooltip_caps_names()
    local ns = setup()
    for _, n in ipairs({ "Fay", "Gus", "Hal", "Ivy" }) do
        _G.TorporSimDB.craftAlts[n .. "-Realm"] = { name = n, profs = { Blacksmithing = bs(280, { spellId = 9964 }) } }
    end
    local l = texts(ns.Tooltip.providers.craft(7969, true))
    eq(l[1], "Can craft: Fay (280), Gus (280), Hal (280) +2 more")
    for _, s in ipairs(l) do assert(not s:find("[\226]"), "no missing glyphs: " .. s) end
end

function T.test_craft_dock_line()
    local ns = setup()
    eq(plain(ns.Craft.WhoLine(7969)), "Can craft: Ann Smith (275)\nCould learn: Cid (260), Bob (240/245)")
    eq(ns.Craft.WhoLine(1234), "", "nothing known: empty")
end

function T.test_john_tool_counts_only()
    local ns = setup()
    ns.Craft.RegisterTools()
    local r = ns.Tools.Call("craft.who", { item = 7969 })
    assert(r.ok, tostring(r.err))
    eq(r.r.can, 1); eq(r.r.learn, 2); eq(r.r.me, false); eq(r.r.prof, "Blacksmithing"); eq(r.r.req, 245)
    local s = ns.Json.encode(r.r)
    assert(not s:find("Ann") and not s:find("Bob") and not s:find("Cid"), "no alt names in John's result: " .. s)
    eq(ns.Tools.Call("craft.who", { item = 3390 }).r.me, true)
    assert(not ns.Tools.Call("craft.who", {}).ok, "item is required")
end

return T
