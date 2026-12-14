-- 4.21 P4.2: the two-pane group finder left column data (master prompt PHASE 4.2). LFGWindow grows to 960x580 and its
-- left column carries quick dungeon chips, Groups (N) cards and Players (N) rows plus Run again; the pure row builders
-- are what this suite pins, the frames only draw them.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "LFGCards", "LFGWindow")
    return ns, ns.LFGWindow
end

local DUNGEONS = {
    { name = "Deadmines", min = 15, max = 24, forever = true, wings = { "GY", "Lib", "Arm", "Cath" } },
    { name = "Stockade", min = 12, max = 20, forever = true },
    { name = "Razorfen Kraul", min = 24, max = 34 },
}

function T.test_window_is_960x580_with_the_four_categories()
    local _, W = setup()
    eq(W.W, 960); eq(W.H, 580)
    eq(#W.CATEGORIES, 4); eq(W.CATEGORIES[1], "Dungeons"); eq(W.CATEGORIES[4], "PvP")
end

function T.test_quick_chips_carry_level_band_forever_badge_and_wing_pills()
    local _, W = setup()
    local chips = W.Chips(18, DUNGEONS)
    eq(chips[1].label, "For your level"); eq(chips[1].kind, "level")
    eq(chips[2].label, "All"); eq(chips[2].kind, "all")
    eq(#chips, 4, "only the two dungeons in the level band")
    eq(chips[3].name, "Deadmines"); eq(chips[3].forever, true); eq(chips[3].wings, "GY|Lib|Arm|Cath")
    eq(chips[4].name, "Stockade"); eq(chips[4].wings, nil)
end

function T.test_group_cards_have_role_slots_pips_and_a_join_action()
    local _, W = setup()
    local row = { id = 11, leader = "Lead-Realm", leaderLevel = 60, leaderClass = 7, age = 30,
        people = { { name = "Tanky-Realm", role = 1 }, { name = "Healy-Realm", role = 2 } } }
    local c = W.GroupCard(row, { fresh = true })
    eq(c.leader, "Lead-Realm"); eq(c.level, 60)
    eq(c.slots.filled, 2); eq(c.slots.open, 3); eq(#c.slots.dots, 5)
    eq(c.pips, "FRESH")
    local c2 = W.GroupCard({ id = 12, leader = "X-Realm", kills = { 1, 1, 1, 0, 0, 0, 0, 0 } }, {})
    eq(c2.pips, "3/8")
    eq(c2.slots.filled, 0); eq(c2.slots.open, 5)
    eq(c.action, "Apply"); eq(c.timer, "0:40")
end

function T.test_player_rows_merge_board_solo_chat_and_guild_cards()
    local _, W = setup()
    local listings = { { id = 1, leader = "Solo-Realm", leaderLevel = 60, leaderClass = 3, members = 1,
        people = { { name = "Solo-Realm", level = 60, classId = 3 } }, zone = "The Barrens" } }
    local posts = { { n = "Bo Smith", d = "Deadmines", r = "tank", at = 1 } }
    local guild = { { n = "Al Wolf", d = "Stockade", r = "dps", at = 2 } }
    local rows = W.Players(listings, posts, guild, { zone = "The Barrens", minutes = 420 })
    eq(#rows, 3)
    eq(rows[1].source, "board"); eq(rows[1].name, "Solo-Realm"); eq(rows[1].dist, "7:00")
    eq(rows[2].source, "chat"); eq(rows[2].name, "Bo Smith"); eq(rows[2].roles[1], "tank")
    eq(rows[3].source, "guild"); eq(rows[3].name, "Al Wolf")
    eq(rows[1].action, "+"); eq(rows[2].action, "Suggest Invite")
end

function T.test_run_again_lists_instances_with_kills_newest_first()
    local _, W = setup()
    local out = W.RunAgain({ ["Stockade"] = 2, ["Deadmines"] = 0, ["Razorfen Kraul"] = 7 })
    eq(#out, 2)
    eq(out[1].name, "Razorfen Kraul"); eq(out[1].kills, 7)
    eq(out[2].name, "Stockade")
    eq(#W.RunAgain(nil), 0)
end

return T