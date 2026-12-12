-- F394 where-to-get sheet on the Planner's Suggested list (clean-room spec blackthornes-equipment.md section 8, interface only): source chips, zone / solo /
-- plan-ahead filters, own faction, turned-in quests dropped, the detail with Take Me There / Queue / Pin / Make goal, the "need X more" money check, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- level 30 shaman wearing 200 (head, weak). Better heads: 210 vendor (Loch Modan, Alliance), 211 vendor (Durotar, Horde), 212 quest (turned in),
-- 213 quest from an Horde starter, 214 quest that is open, 215 dungeon boss drop, 216 crafted, 217 reputation, 218 level 33 vendor, 219 world drop (AH priced)
local DATA = { "200;head;20;leather;;sta=5;Quest: A", "210;head;22;leather;;agi=40;Vendor: Hank (Loch Modan)", "211;head;22;leather;;agi=41;Vendor: Grok (Durotar)",
    "212;head;22;leather;;agi=42;Quest: Old Chore (lvl 20)", "213;head;22;leather;;agi=43;Quest: Orc Chore (lvl 20)", "214;head;22;leather;;agi=44;Quest: New Chore (lvl 20)",
    "215;head;22;leather;;agi=45;The Deadmines - Smite (8.0%)", "216;head;22;leather;;agi=46;Crafted: Leatherworking", "217;head;22;leather;;agi=47;Reputation: Stormpike Guard (Honored)",
    "218;head;33;leather;;agi=48;Vendor: Far Hank (Loch Modan)", "219;head;22;leather;;agi=49;World drop (BoE)", "220;head;22;leather;;agi=60;Molten Core - Ragnaros (10.0%)" }
local MONEY, CALLS
local function setup(o)
    o = o or {}
    Mock.reset({ globals = { UnitLevel = function() return 30 end } })
    _G.TorporSimCharDB, _G.TorporSimDB = nil, nil
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetRealZoneText = function() return o.zone or "Loch Modan" end
    MONEY = o.money or 0
    _G.GetMoney = function() return MONEY end
    _G.IsQuestFlaggedCompleted = function(q) return q == 9002 end
    _G.C_QuestLog = nil
    _G.GetInventoryItemLink = function(_, s) local id = ({ [1] = 200 })[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:30|h[x]|h") end
    local ns = Mock.load("Json", "Settings", "Export", "Track", "Import", "Wanted", "Panels", "Data", "Zones", "Level", "BiS", "Tools", "ArmoryView", "Planner")
    ns.ItemData = o.data or DATA
    ns.Journal = { FavIds = function() return {} end, IsFav = function() return false end,
        Excluded = function(t) return tostring(t):lower():find("molten core", 1, true) ~= nil end }
    ns.Market = { Price = function(id) return (o.prices or { [219] = 12345 })[id] end }
    ns.QuestGraph = { Graph = function() return { q = {
        [9001] = { n = "Old Chore", l = 20, s = "a" }, [9002] = { n = "Old Chore", l = 20, s = "a" }, [9003] = { n = "Orc Chore", l = 20, s = "h" },
        [9004] = { n = "New Chore", l = 20, s = "a" } }, who = { a = { "Giver", "Loch Modan", 30, 40 }, h = { "Orc Giver", "Durotar", 50, 60 } } } end }
    CALLS = { way = {}, marks = {}, queue = {} }
    ns.Way = { Set = function(list) CALLS.way[#CALLS.way + 1] = list; return true end }
    ns.Marks = { Set = function(list) CALLS.marks[#CALLS.marks + 1] = list; return #list end }
    ns.Rep = { SoldWhere = function(id) if id == 210 then return { { npcId = 1, name = "Hank", zone = "Loch Modan", x = 35.5, y = 44.4, price = 50000 } } end return {} end }
    ns.Crafts = { Data = function() return { profs = { Leatherworking = { recipes = { { s = 7777, i = 216, n = "Fancy Helm" } } } } } end }
    ns.Queue = { WindowEnv = function() return { recipe = function() return nil end, maker = function() return nil end } end,
        RecipeOf = function(s) return { spellId = s, itemId = 216, made = 1, reagents = {} } end,
        Add = function(s, n) CALLS.queue[#CALLS.queue + 1] = { s, n }; return 1 end }
    ns.Level.Invalidate()
    return ns
end
local function ids(rows) local o = {}; for _, r in ipairs(rows) do o[#o + 1] = r.itemId end; return o end
local function has(list, id) for _, v in ipairs(list) do if v == id then return true end end return false end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T[^|]*|t", "")) end

function T.test_source_kinds_from_the_item_table_text()
    local ns = setup()
    local P = ns.Planner
    eq(P.SrcOf("Vendor: Hank (Loch Modan) (+1 more)").kind, "vendor"); eq(P.SrcOf("Vendor: Hank (Loch Modan) (+1 more)").zone, "Loch Modan")
    eq(P.SrcOf("Quest: Old Chore (lvl 20)").kind, "quest"); eq(P.SrcOf("Quest: Old Chore (lvl 20)").name, "Old Chore")
    eq(P.SrcOf("Crafted: Leatherworking").kind, "craft")
    eq(P.SrcOf("Reputation: Stormpike Guard (Honored) (+2 more)").kind, "rep"); eq(P.SrcOf("Reputation: Stormpike Guard (Honored) (+2 more)").standing, "Honored")
    local d = P.SrcOf("The Deadmines - Smite (8.0%)")
    eq(d.kind, "drop"); eq(d.zone, "The Deadmines"); eq(d.name, "Smite"); eq(d.group, true, "a boss drop needs a group")
    eq(P.SrcOf("World drop (BoE)").kind, "drop"); eq(P.SrcOf("World drop (BoE)").group, nil)
    eq(P.SrcOf("PvP").kind, "pvp")
    eq(P.SrcOf("").kind, nil)
end

function T.test_ah_is_a_source_when_the_scan_has_a_price()
    local ns = setup()
    local P = ns.Planner
    assert(has(P.Kinds(219), "ah") and has(P.Kinds(219), "drop"), "world drop with a scan price: drop and AH")
    assert(not has(P.Kinds(210), "ah"), "no price, no AH")
end

function T.test_chip_shows_only_that_source_kind()
    local ns = setup()
    local P = ns.Planner
    P.SetFinder({ kind = "vendor" })
    local l = ids(P.Rows({ tab = "sug" }))
    assert(has(l, 210) and not has(l, 216) and not has(l, 214), table.concat(l, ","))
    P.SetFinder({ kind = "ah" })
    l = ids(P.Rows({ tab = "sug" }))
    eq(#l, 1); eq(l[1], 219)
    P.SetFinder({ kind = "craft" }); eq(ids(P.Rows({ tab = "sug" }))[1], 216)
    P.SetFinder({ kind = "rep" }); eq(ids(P.Rows({ tab = "sug" }))[1], 217)
    P.SetFinder({ kind = "quest" }); l = ids(P.Rows({ tab = "sug" })); assert(has(l, 214) and not has(l, 210), table.concat(l, ","))
    P.SetFinder({ kind = "drop" }); l = ids(P.Rows({ tab = "sug" })); assert(has(l, 215) and has(l, 219), table.concat(l, ","))
end

function T.test_other_faction_and_turned_in_quests_are_dropped_everywhere()
    local ns = setup()
    local P = ns.Planner
    local l = ids(P.Rows({ tab = "sug", slot = 1 })) -- no chip: the plain per-slot list too
    assert(not has(l, 211), "the Horde vendor is not yours")
    assert(not has(l, 213), "a quest started in a Horde zone is not yours")
    assert(not has(l, 212), "turned in (one quest of that name is done)")
    assert(has(l, 210) and has(l, 214), table.concat(l, ","))
    P.SetFinder({ solo = true }); l = ids(P.Rows({ tab = "sug" }))
    assert(not has(l, 211) and not has(l, 212) and has(l, 214), table.concat(l, ","))
end

function T.test_zone_filter_keeps_here_and_instance_drops()
    local ns = setup({ zone = "Loch Modan" })
    local P = ns.Planner
    P.SetFinder({ zoneOnly = true })
    local l = ids(P.Rows({ tab = "sug" }))
    assert(has(l, 210) and has(l, 214), "the vendor and the quest giver stand here: " .. table.concat(l, ","))
    assert(has(l, 215), "instance drops stay")
    assert(not has(l, 217), "a reputation reward has no zone here")
    ns = setup({ zone = "Redridge Mountains" })
    ns.Planner.SetFinder({ zoneOnly = true })
    l = ids(ns.Planner.Rows({ tab = "sug" }))
    assert(not has(l, 210) and not has(l, 214) and has(l, 215), table.concat(l, ","))
end

function T.test_solo_filter_drops_group_content()
    local ns = setup()
    local P = ns.Planner
    P.SetFinder({ solo = true })
    local l = ids(P.Rows({ tab = "sug" }))
    assert(not has(l, 215), "a dungeon boss is not solo")
    assert(has(l, 210) and has(l, 216) and has(l, 219), table.concat(l, ","))
end

function T.test_plan_ahead_adds_items_up_to_n_levels_above()
    local ns = setup()
    local P = ns.Planner
    P.SetFinder({ kind = "vendor" })
    assert(not has(ids(P.Rows({ tab = "sug" })), 218), "level 33 is out of reach at 30")
    P.SetFinder({ kind = "vendor", ahead = 3 })
    assert(has(ids(P.Rows({ tab = "sug" })), 218), "plan ahead 3 includes level + 3")
    P.SetFinder({ kind = "vendor", ahead = 2 })
    assert(not has(ids(P.Rows({ tab = "sug" })), 218), "plan ahead 2 does not")
end

function T.test_ties_sort_current_zone_first_and_here_shows_green()
    local ns = setup({ zone = "Loch Modan" })
    local P = ns.Planner
    P.SetFinder({ kind = "vendor" })
    local e = P.WhereList({})
    eq(e[1].c.id, 210, "the vendor in this zone")
    eq(e[1].here, true)
    local rows = P.Rows({ tab = "sug" })
    assert(tostring(rows[1].sub):find("|cff", 1, true), "green sub text: " .. tostring(rows[1].sub))
end

function T.test_a_tie_sorts_this_zone_first()
    local ns = setup({ zone = "Loch Modan", data = { "200;head;20;leather;;sta=5;Quest: A", "301;head;22;leather;;agi=40;Vendor: Far (Westfall)", "302;head;22;leather;;agi=40;Vendor: Near (Loch Modan)" } })
    ns.Planner.SetFinder({ kind = "vendor" })
    eq(ns.Planner.WhereList({})[1].c.id, 302, "tie: this zone first")
end

function T.test_filters_persist_on_the_character()
    local ns = setup()
    local P = ns.Planner
    P.SetFinder({ kind = "quest", solo = true, ahead = 4 })
    local f = _G.TorporSimCharDB.gear.finder
    eq(f.kind, "quest"); eq(f.solo, true); eq(f.ahead, 4)
    eq(P.FinderActive(), true)
    P.SetFinder({}); eq(P.FinderActive(), false)
    P.SetFinder({ ahead = 99 }); eq(P.Finder().ahead, 10, "clamped to 10 levels")
end

function T.test_detail_lists_places_nearest_first_with_vendor_price_and_spot()
    local ns = setup({ zone = "Loch Modan", money = 20000 })
    local P = ns.Planner
    local d = P.Detail(210)
    eq(d.places[1].kind, "vendor"); eq(d.places[1].zone, "Loch Modan"); eq(d.places[1].x, 35.5); eq(d.places[1].price, 50000)
    eq(d.places[1].here, true)
    eq(d.need, 30000, "need 30000 copper more")
    assert(plain(d.needText):find("Need", 1, true) and plain(d.needText):find("more", 1, true), d.needText)
    MONEY = 60000
    eq(P.Detail(210).need, nil, "enough money: no line")
    local q = P.Detail(214)
    eq(q.places[1].kind, "quest"); eq(q.places[1].zone, "Loch Modan"); eq(q.places[1].x, 30); eq(q.places[1].lvl, 20)
    local ah = P.Detail(219)
    local kinds = {}
    for _, p in ipairs(ah.places) do kinds[#kinds + 1] = p.kind end
    assert(has(kinds, "ah") and has(kinds, "drop"), table.concat(kinds, ","))
    for _, p in ipairs(ah.places) do if p.kind == "ah" then eq(p.price, 12345) end end
end

function T.test_take_me_there_hands_the_spot_to_way()
    local ns = setup({ zone = "Loch Modan" })
    local P = ns.Planner
    local ok = P.TakeMeThere(210)
    eq(ok, true); eq(#CALLS.way, 1)
    local g = CALLS.way[1][1]
    eq(g.zone, "Loch Modan"); eq(g.x, 35.5); eq(g.y, 44.4); assert(tostring(g.text):find("Hank", 1, true), tostring(g.text))
    local no, why = P.TakeMeThere(216)
    eq(no, nil); eq(why, "no spot", "a crafted item has no map spot")
end

function T.test_pin_marks_the_spot_and_make_goal_waits_for_its_module()
    local ns = setup()
    local P = ns.Planner
    eq(P.PinIt(214), true); eq(#CALLS.marks, 1); eq(CALLS.marks[1][1].x, 30)
    local no, why = P.MakeGoal(210)
    eq(no, nil); eq(why, "no goal module")
    local made
    ns.Goal = { Make = function(id) made = id; return true end }
    eq(P.MakeGoal(210), true); eq(made, 210)
end

function T.test_queue_adds_the_recipe_that_makes_it()
    local ns = setup()
    local P = ns.Planner
    local r = P.QueueIt(216)
    eq(r, true); eq(CALLS.queue[1][1], 7777); eq(CALLS.queue[1][2], 1)
    local no, why = P.QueueIt(210)
    eq(no, nil); eq(why, "not crafted")
    _G.InCombatLockdown = function() return true end
    eq(select(2, P.QueueIt(216)), "combat")
end

function T.test_buttons_for_a_detail()
    local ns = setup()
    local P = ns.Planner
    local function names(id) local o = {}; for _, b in ipairs(P.Buttons(id)) do o[#o + 1] = b end; return table.concat(o, ",") end
    eq(names(210), "go,pin,goal", "a vendor with a spot")
    eq(names(216), "queue,goal", "crafted: queue, no spot")
end

function T.test_john_tools_counts_only_and_safe_actions()
    local ns = setup({ money = 1 })
    local r = ns.Tools.Call("planner.where_counts", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.vendor, 1); eq(r.r.ah, 1); eq(r.r.craft, 1); eq(r.r.rep, 1)
    for k, v in pairs(r.r) do assert(type(v) == "number" or type(v) == "boolean", k .. " is a count") end
    local f = ns.Tools.Call("planner.where_filter", { kind = "vendor", solo = true, ahead = 0 })
    assert(f.ok, tostring(f.err)); eq(ns.Planner.Finder().kind, "vendor"); eq(ns.Planner.Finder().solo, true); eq(ns.Planner.Finder().ahead, nil)
    local g = ns.Tools.Call("planner.where_go", { n = 1 })
    assert(g.ok, tostring(g.err)); eq(g.r.ok, true); eq(#CALLS.way, 1)
    local s = ns.Tools.Call("planner.where_short", { n = 1 })
    assert(s.ok, tostring(s.err)); eq(s.r.short, true, "1 copper is not enough for 5g"); eq(s.r.need, nil, "no gold in a tool result")
    eq(ns.Tools.Call("planner.where_go", { n = 50 }).r.ok, false)
    for _, v in ipairs({ r.r, f.r, g.r, s.r }) do for _, x in pairs(v) do assert(not tostring(x):find("Hank"), "a name in a tool result") end end
end

-- the page: chips are built, a filter chip click filters, a row click opens the detail with its buttons
local function frame()
    local f = { text = "", shown = false, scripts = {}, clicks = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return frame() end end
        return function(s) return s end
    end })
end
function T.test_page_has_source_chips_and_a_detail_with_buttons()
    local ns = setup({ zone = "Loch Modan", money = 100 })
    _G.CreateFrame = function() return frame() end
    _G.UnitStat = function() return 10 end
    _G.FauxScrollFrame_Update, _G.FauxScrollFrame_GetOffset = nil, nil
    ns.Planner.Build(frame())
    local P = ns.Planner
    local chips = P.SourceChips()
    eq(#chips, 7, "any + six kinds")
    eq(chips[1][2], true, "any source starts on")
    chips[2][3]() -- Vendor
    eq(P.Finder().kind, "vendor")
    P.SourceChips()[2][3]() -- the same chip again clears it
    eq(P.Finder().kind, nil)
    local f = P.FilterChips()
    eq(#f, 3)
    f[1][3](); eq(P.Finder().zoneOnly, true)
    P.FilterChips()[3][3](); eq(P.Finder().ahead, 3)
    P.FilterChips()[3][3](); eq(P.Finder().ahead, 5)
    P.FilterChips()[3][3](); eq(P.Finder().ahead, 10)
    P.FilterChips()[3][3](); eq(P.Finder().ahead, nil, "wraps back to off")
    assert(not plain(P.FilterChips()[3][1]):find("[\226\135]"), "ASCII only: the font has no arrows")
    P.SetFinder({ kind = "vendor" })
    local rows = P.Rows({ tab = "sug", detail = nil })
    rows[1].fn() -- a click on the first row
    local V = ns.ArmoryView.cur
    V.state.detail = 210
    P.Refresh()
    assert(plain(V.detText.text):find("Hank", 1, true), "detail text names the vendor: " .. tostring(V.detText.text))
    assert(plain(V.detText.text):find("Need", 1, true), "money check shown")
    V.detBtns.go.scripts.OnClick(V.detBtns.go)
    eq(#CALLS.way, 1, "Take Me There button")
    V.state.detail = 216; P.Refresh()
    V.detBtns.go.scripts.OnClick(V.detBtns.go)
    assert(V.detNote.text:find("No map spot", 1, true), V.detNote.text)
    _G.CreateFrame = nil
end

function T.test_row_click_selects_the_detail()
    local ns = setup({ zone = "Loch Modan", money = 100 })
    local P = ns.Planner
    local st = { tab = "sug" }
    P.SetFinder({ kind = "vendor" })
    local rows = P.Rows(st)
    rows[1].fn()
    eq(st.detail, rows[1].itemId)
    assert(plain(P.Detail(st.detail).needText), "short of money: the line is there")
end

function T.test_review_excluded_raid_is_no_place()
    local ns = setup()
    local P = ns.Planner
    eq(P.SrcOf("Molten Core - Ragnaros (10.0%)").kind, nil, "an excluded raid parses to no place")
    P.SetFinder({ kind = "drop" })
    assert(not has(ids(P.Rows({ tab = "sug" })), 220), "not in the Drop chip")
    P.SetFinder({})
    assert(not has(ids(P.Rows({ tab = "sug", slot = 1 })), 220), "not in the plain list")
    P.SetFinder({ solo = true })
    assert(not has(ids(P.Rows({ tab = "sug" })), 220))
    eq(#P.Detail(220).places, 0, "no detail text")
    local c = ns.Tools.Call("planner.where_counts", {})
    eq(c.r.total, c.r.vendor + c.r.quest + c.r.drop + c.r.craft + c.r.rep + c.r.ah - (c.r.ah > 0 and 1 or 0), "totals do not count it")
end

local function slotData(list) local o = { "200;head;20;leather;;sta=5;Quest: A" }; for _, l in ipairs(list) do o[#o + 1] = l end; return o end
function T.test_review_plain_list_picks_next_best_usable_per_slot()
    local ns = setup({ data = slotData({ "301;head;22;leather;;agi=60;Vendor: Grok (Durotar)", "302;head;22;leather;;agi=40;Vendor: Hank (Loch Modan)" }) })
    local P = ns.Planner
    assert(has(ids(P.Rows({ tab = "sug" })), 302), "all slots: the next best usable item shows: " .. table.concat(ids(P.Rows({ tab = "sug" })), ","))
    assert(not has(ids(P.Rows({ tab = "sug" })), 301))
    local l = ids(P.Rows({ tab = "sug", slot = 1 }))
    assert(has(l, 302) and not has(l, 301), table.concat(l, ","))
end

function T.test_review_no_empty_soon_header()
    local ns = setup({ data = slotData({ "303;head;33;leather;;agi=70;Vendor: Grok (Durotar)" }) })
    for _, r in ipairs(ns.Planner.Rows({ tab = "sug" })) do assert(not tostring(r.name):find("Soon", 1, true), "empty Soon section: " .. tostring(r.name)) end
end

function T.test_review_queue_and_way_must_really_succeed()
    local ns = setup()
    local P = ns.Planner
    ns.Queue.Add = function() return 0 end
    eq(P.QueueIt(216), nil, "nothing added is not a success")
    ns.Queue.WindowEnv = function() error("boom") end
    eq(P.QueueIt(216), nil, "a failing window env is caught")
    ns.Way.Set = function() return false end
    eq(P.TakeMeThere(210), nil, "Way refused")
end

return T
