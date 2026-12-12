-- F159 (spec naowh-journal-deltas.md A): quest marks on the boss pins of the dungeon Map tab, boss pin states (killed this lockout,
-- next), shift-click pings to the group (consent "pings", group lane, held in combat by Comm.SendGroup), no automatic redraw in
-- combat, and the John tools (F300).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local FLOORS = { ["Stratholme"] = { f = { { n = "Crusader's Square", u = 317 }, { n = "The Gauntlet", u = 318 } },
    p = { { "Timmy the Cruel", 1, 0.5, 0.18 }, { "Baroness Anastari", 2, 0.75, 0.47 }, { "Baron Rivendare", 2, 0.4, 0.6 } },
    r = { { n = "Full (with quests)", k = "quests", s = {
        { k = "enter", f = 1, t = "Enter the dungeon" },
        { k = "boss", f = 1, x = 0.5, y = 0.18, t = "Timmy the Cruel" }, { k = "quest", f = 1, x = 0.5, y = 0.18, t = "Quest: Done One (kill)", q = 1 },
        { k = "floor", f = 2, t = "Change floor: go to The Gauntlet" },
        { k = "boss", f = 2, x = 0.75, y = 0.47, t = "Baroness Anastari" }, { k = "quest", f = 2, x = 0.75, y = 0.47, t = "Quest: Dead Man's Plea (x)", q = 8945 },
        { k = "quest", f = 2, x = 0.75, y = 0.47, t = "Quest: Open One (y)", q = 2 },
        { k = "boss", f = 2, x = 0.4, y = 0.6, t = "Baron Rivendare" }, { k = "quest", f = 2, t = "Quest: Loose (no spot on the map)", q = 3 } } } } } }

local sent, combat
local function setup(o)
    o = o or {}
    Mock.reset()
    sent, combat = {}, false
    _G.print = function() end
    _G.InCombatLockdown = function() return combat end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, { log = { kills = o.kills or {} } }
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(id) return id == 1 end, IsOnQuest = function(id) return id == 8945 end }
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "Journal", "Consent", "DungeonPins")
    ns.GD.Data = function() return { floors = FLOORS } end
    ns.Comm = { SendGroup = function(kind, body) sent[#sent + 1] = { kind, body }; return "mid" end, InGuild = function(s) return s == "Bo-Realm" end }
    return ns, ns.DungeonPins, ns.Journal.DungeonMap("Stratholme", FLOORS, {})
end

function T.test_quest_marks_on_boss_spots_best_state_done_dropped()
    local _, DP, dm = setup()
    local m = DP.QuestMarks(dm)
    eq(m[DP.Key(1, 0.5, 0.18)], nil, "Timmy's only quest is turned in: no mark")
    local b = m[DP.Key(2, 0.75, 0.47)]
    assert(b, "Anastari has a mark")
    eq(b.state, "active", "a quest in your log wins over one you could take")
    eq(#b.quests, 2); eq(b.quests[1].id, 8945); eq(b.quests[1].state, "active"); eq(b.quests[2].state, "open")
    eq(m[DP.Key(2, 0.4, 0.6)], nil, "a quest step with no spot marks no boss")
    _G.C_QuestLog.IsOnQuest = function() return false end
    eq(DP.QuestMarks(dm)[DP.Key(2, 0.75, 0.47)].state, "open", "none in the log: greyed (could take)")
end

function T.test_boss_states_killed_this_lockout_and_next()
    local _, DP, dm = setup({ kills = { { zone = "Stratholme", name = "Timmy the Cruel", at = os.time() } } })
    local s = DP.BossStates(dm.pins, { n = "Stratholme" })
    eq(s[1], "killed"); eq(s[2], "next", "the first boss not killed is next"); eq(s[3], nil)
    local _, DP2, dm2 = setup()
    eq(DP2.BossStates(dm2.pins, { n = "Stratholme" })[1], "next")
end

function T.test_ping_body_roundtrip_and_rejects()
    local _, DP = setup()
    local b = DP.Body("Stratholme", 2, 0.75, 0.47, "Baroness; Anastari|r")
    local p = DP.Parse(b)
    eq(p.dungeon, "Stratholme"); eq(p.floor, 2); eq(p.x, 0.75); eq(p.y, 0.47); eq(p.label, "Baroness Anastarir")
    eq(DP.Parse("1;0;500;500;Stratholme;x"), nil, "floor 0")
    eq(DP.Parse("1;2;1001;500;Stratholme;x"), nil, "x out of the map")
    eq(DP.Parse("1;2;500;500;;x"), nil, "no dungeon")
    eq(DP.Parse("2;2;500;500;Stratholme;x"), nil, "unknown version")
    eq(DP.Parse("1;2;500;500;Stratholme;|TInterface\\Icons\\x:999|t"), nil, "a groupmate's escape codes never reach chat or the map")
    eq(DP.Parse("1;2;500;500;Strat|cffff0000holme;x"), nil, "no escape codes in the dungeon either")
    eq(DP.Parse("1;2;500;500;Stratholme;a\nb"), nil, "no control characters")
    assert(#DP.Body(string.rep("a", 90), 1, 0, 0, string.rep("b", 90)) <= 120, "fits one frame")
end

function T.test_ping_needs_consent_then_group_lane()
    local ns, DP = setup()
    local ok, why = DP.Ping("Stratholme", 2, 0.75, 0.47, "Baroness Anastari")
    eq(ok, nil); eq(why, "consent"); eq(#sent, 0, "nothing without the Yes")
    ns.Consent.Set("pings", true)
    assert(DP.Ping("Stratholme", 2, 0.75, 0.47, "Baroness Anastari"))
    eq(#sent, 1); eq(sent[1][1], DP.KIND); eq(DP.Parse(sent[1][2]).label, "Baroness Anastari")
end

function T.test_received_ping_shown_named_or_non_guild_class_and_expires()
    local ns, DP = setup()
    local lines = {}
    _G.print = function(s) lines[#lines + 1] = s end
    _G.GetPlayerInfoByGUID = function() return "Mage", "MAGE" end
    _G.time = function() return 1000 end
    DP.OnPing("Bo-Realm", DP.Body("Stratholme", 2, 0.75, 0.47, "Baroness Anastari"), nil, "Player-1-B")
    local r = DP.Recent("Stratholme")
    eq(#r, 1); eq(r[1].who, "Bo"); eq(r[1].floor, 2)
    assert(lines[1]:find("Bo pinged Baroness Anastari", 1, true), lines[1])
    DP.OnPing("Xy-Other", DP.Body("Stratholme", 1, 0.5, 0.5, "here"), nil, "Player-2-X")
    eq(DP.Recent("Stratholme")[1].who, "Non-guild Mage", "outsiders by class only")
    eq(#DP.Recent("Stratholme"), 1, "one ping per dungeon: the newest")
    _G.time = function() return 1000 + DP.TTL + 1 end
    eq(#DP.Recent("Stratholme"), 0, "gone after the TTL")
    DP.OnPing("Bo-Realm", "junk", nil, "Player-1-B")
    eq(#DP.Recent("Stratholme"), 0, "junk is dropped")
    _G.time = os.time
end

function T.test_no_pin_redraw_in_combat_deferred()
    local ns, DP = setup()
    local drawn = 0
    ns.JournalView = { Refresh = function() drawn = drawn + 1 end }
    combat = true
    DP.Redraw()
    eq(drawn, 0, "held in combat")
    combat = false
    DP.OnEvent("PLAYER_REGEN_ENABLED")
    eq(drawn, 1, "drawn once after combat")
    DP.OnEvent("PLAYER_REGEN_ENABLED")
    eq(drawn, 1, "nothing pending")
    DP.Redraw(); eq(drawn, 2, "out of combat: at once")
end

function T.test_john_tools_quest_pins_route_and_prepared_ping()
    local ns, DP = setup()
    local TL = ns.Tools
    local r = TL.Call("dungeonmap.quest_pins", { dungeon = "Stratholme" })
    assert(r.ok, r.err)
    eq(#r.r, 1); eq(r.r[1].boss, "Baroness Anastari"); eq(r.r[1].state, "active"); eq(r.r[1].quests[1], "Dead Man's Plea (x)")
    r = TL.Call("dungeonmap.route", { dungeon = "Stratholme" })
    assert(r.ok, r.err)
    eq(r.r.name, "Full (with quests)")
    for _, s in ipairs(r.r.steps) do assert(not s.text:find("Done One", 1, true), "turned-in quests left out") end
    eq(TL.Call("dungeonmap.route", { dungeon = "Nowhere" }).ok, false)
    r = TL.Call("dungeonmap.ping", { dungeon = "Stratholme", boss = "anastari" })
    assert(r.ok, r.err)
    eq(#sent, 0, "prepared only: the player clicks")
    ns.Consent.Set("pings", true)
    TL.Click(#TL.Prepared())
    eq(#sent, 1); eq(DP.Parse(sent[1][2]).floor, 2)
end

function T.test_consent_key_listed_in_privacy()
    local ns = setup()
    assert(ns.Consent.TEXT.pings, "the question text")
    local found
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "pings" then found = true end end
    assert(found, "a Settings > Privacy box")
end

return T
