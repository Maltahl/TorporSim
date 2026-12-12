-- F066: the player's own characters' profession cooldowns (transmutes, cloth) in one list, folded into the Characters page; private:
-- no name, no cooldown row of an alt ever reaches an upload, comms or John.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local NOW = 2000000000
local TIME0 = _G.time -- setup() fakes the clock; test_zz_restore puts it back
local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = { settings = {}, chars = {
        ["Torpor-Realm"] = { name = "Torpor", realm = "Realm", cds = { [11] = NOW + 7200, [12] = NOW - 60 }, cdn = { [11] = "Transmute: Arcanite", [12] = "Mooncloth" } },
        ["Ann-Realm"] = { name = "Ann", realm = "Realm", cds = { [11] = NOW + 3600 }, cdn = { [11] = "Transmute: Arcanite" } },
        ["Bob-Realm"] = { name = "Bob", realm = "Realm" },
    } }
    return Mock.load("Json", "Export", "Chars", "Professions", "Tools", "Alts")
end

function T.test_rows_across_own_characters_soonest_first_ready_flag()
    local ns = setup()
    local rows = ns.Professions.CooldownRows(NOW)
    eq(#rows, 3)
    eq(rows[1].name, "Mooncloth"); eq(rows[1].ready, true); eq(rows[1].who, "Torpor")
    eq(rows[2].who, "Ann"); eq(rows[2].ready, false)
    eq(rows[3].who, "Torpor")
end

function T.test_lines_for_one_character_use_text_without_unicode_ticks()
    local ns = setup()
    local l = ns.Professions.CooldownLines(_G.TorporSimDB.chars["Torpor-Realm"], NOW)
    eq(#l, 2)
    assert(l[1]:find("Mooncloth") and l[1]:find("ready"), l[1])
    assert(l[2]:find("Transmute: Arcanite") and l[2]:find("2 h"), l[2])
    for _, s in ipairs(l) do assert(not s:find("\226"), "no non-ASCII glyph the font lacks") end
end

function T.test_scan_keeps_names_bounded_and_drops_old_ready_ones()
    local ns = setup()
    local ids = {}
    for i = 1, 100 do ids[i] = i + 1000 end
    _G.C_TradeSkillUI = { GetAllRecipeIDs = function() return ids end, GetRecipeCooldown = function() return 3600 end,
        GetRecipeInfo = function(id) return { name = "Recipe " .. id } end }
    local e = _G.TorporSimDB.chars["Torpor-Realm"]
    e.cds[99] = NOW - 8 * 86400; e.cdn[99] = "Old"
    ns.Alts.ScanCooldowns()
    local n = 0
    for _ in pairs(e.cds) do n = n + 1 end
    assert(n <= 40, "bounded: " .. n)
    eq(e.cds[99], nil, "ready for over a week: forgotten"); eq(e.cdn[99], nil)
    local any; for id in pairs(e.cds) do any = id end
    assert(e.cdn[any], "a name kept with each cooldown")
end

function T.test_john_tool_has_counts_only_no_names()
    local ns = setup()
    local c = ns.Tools.Call("professions.cooldowns", {}); assert(c.ok, tostring(c.err)); local r = c.r
    eq(r.ready, 1); eq(r.waiting, 2); eq(r.nextMinutes, 60)
    local J = ns.Json.encode(r)
    for _, k in ipairs({ "Torpor", "Ann", "Bob", "Arcanite", "Mooncloth" }) do assert(not J:find(k, 1, true), "leaks " .. k) end
end

function T.test_characters_detail_carries_the_cooldown_lines()
    local ns = setup()
    local e = _G.TorporSimDB.chars["Ann-Realm"]
    local D = ns.Chars.Detail(e, "Ann-Realm", false, NOW)
    eq(#D.cooldowns, 1); assert(D.cooldowns[1]:find("Transmute: Arcanite"), D.cooldowns[1])
    eq(#ns.Chars.Detail(_G.TorporSimDB.chars["Bob-Realm"], "Bob-Realm", false, NOW).cooldowns, 0)
end

function T.test_private_fields_list_has_cdn()
    local ns = setup()
    local has = false
    for _, k in ipairs(ns.Alts.PRIVATE) do if k == "cdn" then has = true end end
    assert(has, "cdn is owner-only")
end

function T.test_zz_restore_time() _G.time = TIME0 end -- no leak into later test files
return T
