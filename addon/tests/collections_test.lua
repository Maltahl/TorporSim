-- Collections.lua (F343): mounts, companion pets, recipes and titles per character with missing-source hints; the Characters
-- sub-view lines, the export counts (no alt names / gold), John's read tools. Toys are absent on Forever (no C_ToyBox).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function apis()
    local mounts = { [1] = { "Brown Horse", 458, 132261, "Vendor: Stable Master", true }, [2] = { "Black Wolf", 459, 132267, "", false },
        [3] = { "Swift Raptor", 460, 132280, "Drop: some beast", false } }
    _G.C_MountJournal = {
        GetMountIDs = function() return { 1, 2, 3 } end,
        GetMountInfoByID = function(id) local m = mounts[id]; return m[1], m[2], m[3], false, true, 1, false, false, nil, false, m[5], id end,
        GetMountInfoExtraByID = function(id) return nil, nil, mounts[id][4] end,
    }
    local pets = { { "Cat", 132, true, 1 }, { "Rat", 133, false, 2 } }
    _G.C_PetJournal = {
        GetNumPets = function() return 2, 1 end,
        GetPetInfoByIndex = function(i) local p = pets[i]; return "guid" .. i, p[4], p[3], nil, 1, false, false, p[1], 134000 + i, 1, 0, "Found in the wild" end,
    }
    _G.GetNumTitles = function() return 3 end
    _G.IsTitleKnown = function(i) return i == 2 end
    _G.GetTitleName = function(i) return ({ "Private %s", "Sergeant %s", "Scout %s" })[i] end
    _G.C_ToyBox = nil
end

local function load()
    Mock.reset(); _G.print = function() end; _G.TorporSimDB = {}
    apis()
    return Mock.load("Json", "Settings", "Tools", "Collections")
end

function T.test_scan_counts_and_missing_with_hints()
    local ns = load()
    local s = ns.Collections.Scan()
    eq(s.mounts.n, 1, "mounts owned"); eq(s.mounts.total, 3, "mounts total")
    eq(#s.mounts.miss, 2); eq(s.mounts.miss[1].name, "Black Wolf")
    assert(s.mounts.miss[1].icon, "mount icon kept")
    eq(s.mounts.miss[1].hint, "Not collected yet: ask the guild or check a vendor or drop list", "generic hint when the client gives no source")
    eq(s.mounts.miss[2].hint, "Drop: some beast", "client source text as hint")
    eq(s.pets.n, 1); eq(s.pets.total, 2); eq(s.pets.miss[1].name, "Rat")
    eq(s.titles.n, 1); eq(s.titles.total, 3)
    assert(s.toys == nil, "no toys on Forever")
end

function T.test_absent_apis_do_not_error()
    local ns = load()
    _G.C_MountJournal, _G.C_PetJournal, _G.GetNumTitles = nil, nil, nil
    local s = ns.Collections.Scan()
    assert(s.mounts == nil and s.pets == nil and s.titles == nil)
    _G.C_MountJournal = { GetMountIDs = function() error("boom") end }
    assert(ns.Collections.Scan().mounts == nil, "pcall around the journal")
end

function T.test_hint_from_farm_data()
    local ns = load()
    ns.GD = { Data = function() return { farms = { { "m", "Hogger", "Elwynn Forest", 1, 5, 1, { { 5001, 1, 1 } }, "" } } } end }
    _G.C_Item = { GetItemInfo = function(id) return id == 5001 and "Black Wolf" or nil end }
    eq(ns.Collections.Hint("mount", "Black Wolf", ""), "Drops from Hogger in Elwynn Forest")
    eq(ns.Collections.Hint("recipe", "x", ""), "Learn it from a trainer, a vendor or a drop")
end

function T.test_bounded_and_counts_only_export()
    local ns = load()
    local big = {}
    for i = 1, 500 do big[i] = i end
    _G.C_MountJournal.GetMountIDs = function() return big end
    _G.C_MountJournal.GetMountInfoByID = function(id) return "M" .. id, id, 1, false, true, 1, false, false, nil, false, false, id end
    local s = ns.Collections.Scan()
    eq(s.mounts.total, 500); assert(#s.mounts.miss <= ns.Collections.MISS_MAX, "missing list capped")
    local e = { coll = s, money = 12345, name = "Altname", bags = { { 1 } }, mail = { 1 } }
    local x = ns.Collections.Export(e)
    eq(x.mounts.n, 0); eq(x.mounts.total, 500)
    local json = ns.Json and ns.Json.encode and ns.Json.encode(x) or ""
    assert(not json:find("Altname") and not json:find("12345") and not json:find("M1\""), "counts only")
    assert(x.mounts.miss == nil, "no missing lists on the wire")
end

function T.test_lines_for_the_characters_view()
    local ns = load()
    local e = { coll = ns.Collections.Scan() }
    local m = ns.Collections.Lines(e)
    eq(m.rows[1].label, "Mounts"); eq(m.rows[1].text, "1 / 3")
    eq(m.rows[2].label, "Companion pets"); eq(m.rows[3].label, "Titles", "no recipes without a trade skill cache")
    local c = ns.Collections.Scan(); c.recipes = { n = 40, profs = 2 }
    local m2 = ns.Collections.Lines({ coll = c })
    eq(m2.rows[3].label, "Recipes"); eq(m2.rows[3].text, "40 in 2")
    eq(m.missing[1].kind, "mount"); assert(m.missing[1].icon and m.missing[1].hint)
    eq(ns.Collections.Lines({}).rows, nil, "never scanned")
end

function T.test_chars_detail_and_export_carry_collections()
    local ns = Mock.load("Json", "Settings", "Chars", "Collections")
    Mock.reset(); apis(); _G.TorporSimDB = {}
    ns = Mock.load("Json", "Settings", "Chars", "Collections")
    local e = ns.Chars.Save()
    assert(e.coll and e.coll.mounts.n == 1, "Save scans the collections")
    local D = ns.Chars.Detail(e, ns.Chars.Key(), true, 0, {})
    assert(D.coll and D.coll.rows, "detail has the collections block")
    eq(D.coll.rows[1].text, "1 / 3")
end

function T.test_john_tool_is_a_read_tool()
    local ns = load()
    local def = ns.Tools.reg["collections.summary"]
    assert(def, "registered"); eq(def.kind, "read")
    assert(not ns.Tools.ProtectedName("collections.summary"))
    ns.Collections.Save()
    local r = ns.Tools.Call("collections.summary", {})
    assert(r.ok, tostring(r.err)); eq(r.r.mounts, "1/3")
end

function T.test_no_excluded_raid_names_in_module()
    local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
    local f = assert(io.open(dir .. "/../TorporSim/Collections.lua")); local src = f:read("*a"); f:close()
    for _, bad in ipairs({ "Molten Core", "Blackwing Lair", "Zul'Gurub", "Ahn'Qiraj" }) do assert(not src:find(bad, 1, true), bad) end
end

return T
