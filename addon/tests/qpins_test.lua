-- QuestPins.lua (F235): quest giver + objective pins, tooltip lines, nameplate marks, party objective sharing. Spec
-- torpor-specs/specs/naowh-quest-pins.md (clean-room, behaviour only). Pure logic + fakes; no frames are drawn here.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local realPrint = _G.print
local function wrap(f) -- restores _G after each test (issecretvalue, C_ChatInfo, ... must not leak into other test files)
    return function()
        local snap = {}
        for k, v in pairs(_G) do snap[k] = v end
        local ok, err = pcall(f)
        for k in pairs(_G) do if snap[k] == nil then _G[k] = nil end end
        for k, v in pairs(snap) do _G[k] = v end
        _G.print = realPrint
        assert(ok, err)
    end
end

-- quest 100: 3 wolves (creature 5, two camps close together + one far), pelts (item 1: dropped by 6 on map 12 and 7 on map 99),
-- and a second item (item 2: creature 8). Hand-in npc on map 12.
local function data()
    return { quests = { [100] = { title = "Wolves", level = 10, objectives = {
        { item = false, index = 1, text = "Wolf slain", sources = { { kind = "creature", id = 5, name = "Wolf", map = 12, camps = { { 10, 10 }, { 11, 11 }, { 50, 50 } } } } },
        { item = true, index = 1, text = "Wolf Pelt", sources = { { kind = "creature", id = 6, name = "Alpha", map = 12, camps = { { 30, 30 } } },
            { kind = "creature", id = 7, name = "Far", map = 99, camps = { { 5, 5 }, { 6, 6 }, { 7, 7 } } } } },
        { item = true, index = 2, text = "Wolf Fang", sources = { { kind = "creature", id = 8, name = "Fang", map = 12, camps = { { 70, 70 } } } } },
    }, handin = { npc = 9, map = 12, x = 20, y = 20 } } },
        rev = { creature = { [5] = { { 100, 1 } }, [6] = { { 100, 2 } }, [8] = { { 100, 3 } } }, object = {}, item = { [1] = { { 100, 2 } } } } }
end
local function obj(have, need, item) return { have = have, need = need, finished = have >= need, type = item and "item" or "monster" } end
local function load(extra)
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB = { comms = { consent = { qparty = true } } }
    local ns = Mock.load("Json", "Settings", "Tools", "Consent", "QuestPins")
    ns.QuestPins.data = data()
    return ns, ns.QuestPins
end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

T.test_pin_passthrough_overridden = wrap(function()
    local _, QP = load()
    local called = 0
    local base = { CheckMouseButtonPassthrough = function() called = called + 1 end, SetPassThroughButtons = function() called = called + 1 end }
    local orig = base.CheckMouseButtonPassthrough
    local pin = QP.MakePin(base)
    pin:CheckMouseButtonPassthrough("LeftButton")
    eq(called, 0, "the protected pass-through setter is never reached")
    assert(pin.CheckMouseButtonPassthrough ~= orig)
end)

T.test_no_giver_map_skips_refresh = wrap(function()
    local _, QP = load()
    local calls = 0
    local givers = { { qid = 1, map = 12, x = 1, y = 1 } }
    local r = QP.GiverPins(givers, 77, function() calls = calls + 1; return "open" end, {}, { givers = true })
    eq(#r, 0); eq(calls, 0, "no status lookup on a map with no giver")
    r = QP.GiverPins(givers, 12, function() calls = calls + 1; return "open" end, {}, { givers = true })
    eq(#r, 1); eq(calls, 1)
end)

T.test_giver_flavours_and_hidden = wrap(function()
    local _, QP = load()
    local givers = { { qid = 1, map = 12, x = 1, y = 1 }, { qid = 2, map = 12, x = 2, y = 2, repeatable = true }, { qid = 3, map = 12, x = 3, y = 3, dungeon = true },
        { qid = 4, map = 12, x = 4, y = 4, pvp = true }, { qid = 5, map = 12, x = 5, y = 5, chain = true }, { qid = 6, map = 12, x = 6, y = 6 } }
    local st = function(g) return g.qid == 6 and "done" or "open" end
    local r = QP.GiverPins(givers, 12, st, { [1] = true }, { givers = true, pvp = false })
    local by = {}; for _, p in ipairs(r) do by[p.qid] = p end
    eq(by[1], nil, "hidden quest gets no pin"); eq(by[2].style, "repeat"); eq(by[3].style, "dungeon"); eq(by[4], nil, "pvp off: none")
    eq(by[6], nil, "done quest: no pin")
    r = QP.GiverPins(givers, 12, st, {}, { givers = true, pvp = true, only_chains = true })
    by = {}; for _, p in ipairs(r) do by[p.qid] = p end
    assert(by[5] and by[3] and not by[1] and not by[2], "chains only keeps chain + dungeon quests")
    eq(#QP.GiverPins(givers, 12, st, {}, { givers = false }), 0, "switch off")
end)

T.test_hidden_quest_no_pins_but_listed = wrap(function()
    local _, QP = load()
    QP.data = data()
    local pins = QP.ObjectivePins({ [100] = { complete = false, objectives = { obj(0, 3), obj(0, 1, true), obj(0, 1, true) } } }, 12, { [100] = true })
    eq(#pins, 0, "hidden: no pins")
    local list = QP.Listed({ [100] = { complete = false, objectives = {} } }, { [100] = true })
    eq(#list, 1, "still listed"); eq(list[1].hidden, true)
end)

T.test_objective_pin_by_kind_position = wrap(function()
    local _, QP = load()
    -- the second ITEM objective is done: only its (fang) pins go; the kill and the first item stay
    local log = { [100] = { complete = false, objectives = { obj(0, 3), obj(0, 1, true), obj(1, 1, true) } } }
    local pins = QP.ObjectivePins(log, 12, {})
    local seen = {}
    for _, p in ipairs(pins) do for _, q in ipairs(p.quests) do seen[q.text] = true end end
    assert(seen["Wolf slain"] and seen["Wolf Pelt"], "kill + first item stay")
    eq(seen["Wolf Fang"], nil, "second item done: its pins gone")
end)

T.test_position_zero_waits_for_all = wrap(function()
    local _, QP = load()
    local d = data()
    d.quests[100].objectives[2].index, d.quests[100].objectives[3].index = 0, 0 -- order unknown for both items
    QP.data = d
    local log = { [100] = { complete = false, objectives = { obj(3, 3), obj(0, 1, true), obj(1, 1, true) } } }
    local function texts()
        local s = {}
        for _, p in ipairs(QP.ObjectivePins(log, 12, {})) do for _, q in ipairs(p.quests) do s[q.text] = true end end
        return s
    end
    local s = texts()
    assert(s["Wolf Pelt"] and s["Wolf Fang"], "one item still open: both unknown-position pins stay")
    log[100].objectives[2] = obj(1, 1, true)
    s = texts()
    eq(s["Wolf Pelt"], nil, "all items done: pins go"); eq(s["Wolf Fang"], nil)
end)

T.test_complete_quest_only_handin = wrap(function()
    local _, QP = load()
    local pins = QP.ObjectivePins({ [100] = { complete = true, objectives = { obj(3, 3), obj(1, 1, true), obj(1, 1, true) } } }, 12, {})
    eq(#pins, 1); eq(pins[1].kind, "handin"); eq(pins[1].x, 20)
    local none = QP.ObjectivePins({ [100] = { complete = false, failed = true, objectives = { obj(0, 3) } } }, 12, {})
    eq(#none, 0, "failed: nothing")
end)
T.test_failed_quest_no_pins = T.test_complete_quest_only_handin

T.test_camps_merge_within_3_percent = wrap(function()
    local _, QP = load()
    local m = QP.MergeCamps({ { 10, 10 }, { 11, 11 }, { 50, 50 } }, 3)
    eq(#m, 2, "two near spawns are one camp"); eq(m[1].n, 2)
    assert(math.abs(m[1].x - 10.5) < 1e-6 and math.abs(m[1].y - 10.5) < 1e-6, "camp is the mean")
    eq(#QP.MergeCamps({ { 10, 10 }, { 14, 10 } }, 3), 2, "4 apart stays two")
end)

T.test_pins_of_one_spot_share_and_list_each_quest = wrap(function()
    local _, QP = load()
    local d = data()
    d.quests[101] = { title = "More wolves", objectives = { { item = false, index = 1, text = "Wolf culled",
        sources = { { kind = "creature", id = 5, name = "Wolf", map = 12, camps = { { 10.5, 10.5 } } } } } }, handin = { npc = 9, map = 12, x = 20, y = 20 } }
    QP.data = d
    local pins = QP.ObjectivePins({ [100] = { complete = false, objectives = { obj(0, 3), obj(1, 1, true), obj(1, 1, true) } },
        [101] = { complete = false, objectives = { obj(0, 5) } } }, 12, {})
    local shared
    for _, p in ipairs(pins) do if #p.quests == 2 then shared = p end end
    assert(shared, "one pin lists both quests")
end)

T.test_sources_on_giver_map_preferred_max_4 = wrap(function()
    local _, QP = load()
    local src = {}
    for i = 1, 6 do src[i] = { id = i, map = 12, camps = { { i, i } } } end
    src[7] = { id = 7, map = 99, camps = { { 1, 1 }, { 2, 2 }, { 3, 3 }, { 4, 4 }, { 5, 5 } } }
    local r = QP.PickSources(src, 12, 4)
    eq(#r, 4)
    for _, s in ipairs(r) do eq(s.map, 12, "giver map only when any exist there") end
    local far = QP.PickSources({ src[7], { id = 8, map = 98, camps = { { 1, 1 } } } }, 12, 4)
    eq(far[1].id, 7, "none on the map: all kept, most spawns first"); eq(#far, 2)
end)

T.test_minimap_skips_game_marked_givers = wrap(function()
    local _, QP = load()
    local pins = { { qid = 1, x = 50, y = 50 }, { qid = 2, x = 90, y = 90 }, { qid = 3, x = 50.5, y = 50, grey = true } }
    local r = QP.MinimapFilter(pins, 50, 50, 5, false)
    local ids = {}; for _, p in ipairs(r) do ids[p.qid] = true end
    eq(ids[1], nil, "inside the game's own mark radius: skipped"); eq(ids[2], true)
    eq(ids[3], true, "a grey giver is ours while low-level tracking is off")
    r = QP.MinimapFilter(pins, 50, 50, 5, true)
    eq(#r, 1, "tracking on: the game marks the grey one too")
    eq(pins[1].x, 50, "own copies: the input list is not touched")
end)

T.test_tooltip_adds_nothing_when_game_has_quest_line = wrap(function()
    local _, QP = load()
    local log = { [100] = { complete = false, objectives = { obj(1, 3), obj(0, 1, true), obj(0, 1, true) } } }
    local l = QP.TooltipLines("creature", 5, log, false, {})
    eq(#l, 1); assert(l[1]:find("Wolves", 1, true) and l[1]:find("1/3", 1, true), l[1])
    eq(#QP.TooltipLines("creature", 5, log, true, {}), 0, "the game already shows a quest line")
    local party = { ["Player-1-A"] = { name = "Alice", guild = true, [100] = { [1] = { have = 2, need = 3, isItem = false } } } }
    l = QP.TooltipLines("creature", 5, log, true, party)
    eq(#l, 1, "only the party line"); assert(l[1]:find("Alice", 1, true) and l[1]:find("2/3", 1, true), l[1])
    party["Player-1-B"] = { name = "Zed", guild = false, class = "Mage", [100] = { [1] = { have = 0, need = 3, isItem = false } } }
    l = QP.TooltipLines("creature", 5, log, true, party)
    eq(#l, 2)
    for _, s in ipairs(l) do eq(s:find("Zed", 1, true), nil, "non-guild names never shown") end
    assert(l[1]:find("Non-guild Mage", 1, true) or l[2]:find("Non-guild Mage", 1, true))
    eq(#QP.TooltipLines("creature", 5, log, false, {}, { tooltips = false }), 0, "switch off")
end)

T.test_objective_count_kept_clear_of_kill_tag = wrap(function()
    local _, QP = load()
    local log = { [100] = { complete = false, objectives = { obj(1, 3), obj(0, 1, true), obj(0, 1, true) } } }
    local l = QP.TooltipLines("creature", 5, log, false, {})
    eq(l[1]:find("kills", 1, true), nil)
    eq(QP.PlateText(5, log), "1/3", "the plate count is its own text")
    eq(QP.PlateSide, "right", "quest count has its own side; the kill tag sits on the left")
end)

T.test_nameplate_secret_guid_no_icon = wrap(function()
    local _, QP = load()
    local log = { [100] = { complete = false, objectives = { obj(1, 3), obj(0, 1, true), obj(0, 1, true) } } }
    eq(QP.PlateNpc("Creature-0-1-2-3-5-0000000001"), 5)
    eq(QP.PlateNpc("Player-1-0000000A"), nil)
    _G.issecretvalue = function(v) return v == "SECRET" end
    eq(QP.PlateNpc("SECRET"), nil, "a secret GUID gives no icon")
    eq(QP.PlateWants("SECRET", false, log), false)
    eq(QP.PlateWants("Creature-0-1-2-3-5-0000000001", false, log), true)
    eq(QP.PlateWants("Creature-0-1-2-3-99-0000000001", false, log), false, "no quest needs it")
end)

T.test_forbidden_plate_skipped = wrap(function()
    local _, QP = load()
    local log = { [100] = { complete = false, objectives = { obj(1, 3), obj(0, 1, true), obj(0, 1, true) } } }
    eq(QP.PlateWants("Creature-0-1-2-3-5-0000000001", true, log), false)
end)

T.test_xp_scale_80_60_50 = wrap(function()
    local _, QP = load()
    eq(QP.XPScale(15, 10, 1000, 60), 1000, "5 over: full")
    eq(QP.XPScale(16, 10, 1000, 60), 800); eq(QP.XPScale(17, 10, 1000, 60), 600); eq(QP.XPScale(30, 10, 1000, 60), 500)
    eq(QP.XPScale(60, 55, 1000, 60), nil, "max level: nothing")
    eq(QP.XPScale(10, 20, 1000, 60), 1000, "quests above you: full")
end)

---------------------------------------------------------------- party
local function party(o)
    o = o or {}
    local ns, QP = load()
    _G.TorporSimDB.settings = { qpins = { party = true } }
    local sent, combat, raid, lock = {}, false, false, false
    _G.InCombatLockdown = function() return combat end
    _G.IsInRaid = function() return raid end
    _G.IsInGroup = function() return true end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return lock end }
    QP.send = function(body) sent[#sent + 1] = body; if o.refuse then return nil end; return "mid" end
    ns.Comm = { GUIDOf = function(s) return o.guid or "Player-1-A" end, InGuild = function(s) return true end }
    local log = { [100] = { complete = false, objectives = { obj(1, 3), obj(0, 1, true), obj(0, 1, true) } } }
    QP.ReadLog = function() return log end
    return ns, QP, sent, { log = log, combat = function(v) combat = v end, raid = function(v) raid = v end, lock = function(v) lock = v end }
end

T.test_party_delta_after_snapshot = wrap(function()
    local _, QP, sent, c = party()
    QP.Flush()
    eq(#sent, 1); eq(sent[1]:sub(1, 1), "S", "first send is a full snapshot")
    assert(#sent[1] < 250)
    QP.Flush()
    eq(#sent, 1, "nothing changed: nothing sent")
    c.log[100].objectives[1] = obj(2, 3)
    QP.Flush()
    eq(#sent, 2); eq(sent[2]:sub(1, 1), "D", "then only deltas"); assert(sent[2]:find("100", 1, true) and not sent[2]:find("200", 1, true))
end)

T.test_party_refused_send_forces_snapshot = wrap(function()
    local ns, QP, sent, c = party({ refuse = true })
    QP.Flush()
    eq(#sent, 1)
    QP.send = function(body) sent[#sent + 1] = body; return "mid" end
    c.log[100].objectives[1] = obj(2, 3)
    QP.Flush()
    eq(sent[2]:sub(1, 1), "S", "a refused send makes the next one a full snapshot")
end)

T.test_party_never_raid_or_combat = wrap(function()
    local _, QP, sent, c = party()
    c.combat(true); QP.Flush(); eq(#sent, 0, "combat")
    c.combat(false); c.lock(true); QP.Flush(); eq(#sent, 0, "chat lockdown")
    c.lock(false); c.raid(true); QP.Flush(); eq(#sent, 0, "raid")
    c.raid(false); QP.Flush(); eq(#sent, 1, "flushed once the gate is open")
    _G.TorporSimDB.comms.consent.qparty = false
    c.log[100].objectives[1] = obj(2, 3); QP.Flush(); eq(#sent, 1, "no consent: nothing sent")
end)

T.test_party_snapshot_splits_under_250_bytes = wrap(function()
    local _, QP, sent, c = party()
    for q = 200, 230 do c.log[q] = { complete = false, objectives = { obj(1, 3), obj(2, 5), obj(0, 1, true) } } end
    QP.Flush()
    assert(#sent > 1, "split into several messages")
    for _, b in ipairs(sent) do assert(#b < 250, #b) end
    eq(sent[1]:sub(1, 1), "S"); eq(sent[2]:sub(1, 1), "M")
    local got = {}
    for _, b in ipairs(sent) do QP.Parse(b, got) end
    eq(got[225][1].need, 3)
end)

T.test_party_accepts_and_stores_by_guid = wrap(function()
    local _, QP = party()
    eq(QP.OnMessage("Alice-Realm", "S;100:1=2/3/0,2=0/1/1", {}, "Player-1-A"), true)
    eq(QP.members["Player-1-A"][100][1].have, 2)
    eq(QP.members["Player-1-A"][100][2].isItem, true)
    eq(QP.OnMessage("Alice-Realm", "D;100:1=3/3/0;101:-", {}, "Player-1-A"), true)
    eq(QP.members["Player-1-A"][100][1].have, 3)
    eq(QP.OnMessage("Alice-Realm", "D;100:-", {}, "Player-1-A"), true)
    eq(QP.members["Player-1-A"][100], nil, "quest dropped by a delta")
end)

T.test_party_rejects_guid_mismatch = wrap(function()
    local _, QP = party({ guid = "Player-1-OTHER" })
    eq(QP.OnMessage("Alice-Realm", "S;100:1=2/3/0", {}, "Player-1-A"), false)
    eq(QP.members["Player-1-A"], nil)
    eq(QP.OnMessage("Alice-Realm", "S;100:1=2/3/0", {}, nil), false, "no GUID")
    _G.issecretvalue = function(v) return v == "Player-1-OTHER" end
    eq(QP.OnMessage("Alice-Realm", "S;100:1=2/3/0", {}, "Player-1-OTHER"), false, "secret GUID")
end)

T.test_party_caps_drop_whole_message = wrap(function()
    local _, QP = party()
    eq(QP.OnMessage("Alice-Realm", "S;100:1=1000/3/0", {}, "Player-1-A"), false, "count over 999")
    eq(QP.OnMessage("Alice-Realm", "S;100:1=1/3/0;101:1=5/3/0;102:1=1/3/0;103:1=x/3/0", {}, "Player-1-A"), false, "bad field")
    eq(QP.members["Player-1-A"], nil, "nothing of a bad message stored")
    local many = {}
    for i = 1, 36 do many[i] = (100 + i) .. ":1=1/2/0" end
    eq(QP.OnMessage("Alice-Realm", "S;" .. table.concat(many, ";"), {}, "Player-1-A"), false, "more than 35 quests")
    local o = {}
    for i = 1, 11 do o[i] = i .. "=1/2/0" end
    eq(QP.OnMessage("Alice-Realm", "S;100:" .. table.concat(o, ","), {}, "Player-1-A"), false, "more than 10 objectives")
end)

T.test_party_raid_and_no_consent_ignored = wrap(function()
    local _, QP, _, c = party()
    c.raid(true)
    eq(QP.OnMessage("Alice-Realm", "S;100:1=2/3/0", {}, "Player-1-A"), false, "never raid")
    c.raid(false)
    _G.TorporSimDB.comms.consent.qparty = false
    eq(QP.OnMessage("Alice-Realm", "S;100:1=2/3/0", {}, "Player-1-A"), false, "no consent: nothing taken")
end)

T.test_party_ask_answers_with_snapshot_and_leave_clears = wrap(function()
    local _, QP, sent = party()
    QP.members["Player-1-A"] = { [100] = { [1] = { have = 1, need = 2 } } }
    eq(QP.OnMessage("Alice-Realm", "A", {}, "Player-1-A"), true)
    eq(sent[#sent]:sub(1, 1), "S", "an ask is answered with a snapshot")
    local n = #sent
    _G.IsInGroup = function() return false end
    QP.OnGroupUpdate()
    eq(count(QP.members), 0, "party progress dropped on leave")
end)

T.test_party_solo_to_pair_asks_and_snapshots = wrap(function()
    local _, QP, sent = party()
    local grouped, n = false, 1
    _G.IsInGroup = function() return grouped end
    _G.GetNumGroupMembers = function() return n end
    QP.OnGroupUpdate() -- solo
    eq(#sent, 0)
    grouped, n = true, 2 -- two solo players form a group
    QP.OnGroupUpdate()
    eq(sent[1], "A", "the first group update with a partner asks once")
    eq(QP.forceSnap, true, "and a snapshot is due")
    QP.OnGroupUpdate()
    eq(#sent, 1, "no second ask for the same group")
end)

T.test_party_send_never_queues_in_comm_and_prunes_members = wrap(function()
    local ns, QP, _, c = party()
    local calls = 0
    ns.Comm.SendGroup = function() calls = calls + 1; return "mid" end
    QP.send = nil
    -- the default sender is the module's own: reload it by clearing the override through a fresh load
    local ns2, QP2 = load()
    _G.TorporSimDB.settings = { qpins = { party = true } }
    _G.TorporSimDB.comms.consent.qparty = true
    ns2.Comm = { SendGroup = function() calls = calls + 1; return "mid" end }
    _G.IsInGroup = function() return true end
    _G.IsInRaid = function() return false end
    _G.InCombatLockdown = function() return true end
    eq(QP2.send("S;"), nil, "in combat: refused here, never left to Comm's held queue")
    _G.InCombatLockdown = function() return false end
    _G.IsInRaid = function() return true end
    eq(QP2.send("S;"), nil, "raid: never")
    eq(calls, 0)
    _G.IsInRaid = function() return false end
    eq(QP2.send("S;"), "mid")
    -- members who are not in the group any more are dropped
    QP2.members["Player-1-A"] = { [100] = {} }; QP2.members["Player-1-GONE"] = { [100] = {} }
    _G.GetNumGroupMembers = function() return 2 end
    _G.UnitGUID = function(u) return u == "party1" and "Player-1-A" or "Player-1-ME" end
    QP2.OnGroupUpdate()
    assert(QP2.members["Player-1-A"] and not QP2.members["Player-1-GONE"], "pruned")
end)

T.test_hidden_guards_missing_db = wrap(function()
    local _, QP = load()
    _G.TorporSimDB = nil
    eq(QP.Hide(5), true); eq(QP.Hidden()[5], true)
end)

local function instantTimer() _G.C_Timer = { After = function(_, f) f() end } end

T.test_party_join_in_combat_asks_and_snapshots_after_regen = wrap(function()
    local _, QP, sent, c = party()
    instantTimer()
    local n = 1
    _G.GetNumGroupMembers = function() return n end
    QP.OnGroupUpdate()
    c.combat(true); n = 2
    QP.OnGroupUpdate()
    eq(#sent, 0, "nothing in combat")
    c.combat(false)
    QP.OnEvent("PLAYER_REGEN_ENABLED")
    eq(sent[1], "A", "the ask that was due goes out after combat")
    eq(sent[2] and sent[2]:sub(1, 1), "S", "and a full snapshot, not a delta")
end)

T.test_party_enable_consent_while_grouped_asks = wrap(function()
    local _, QP, sent = party()
    instantTimer()
    _G.TorporSimDB.comms.consent.qparty = false
    _G.GetNumGroupMembers = function() return 2 end
    QP.OnGroupUpdate() -- joined while sharing was off
    eq(#sent, 0)
    _G.TorporSimDB.comms.consent.qparty = true
    QP.OnEvent("QUEST_LOG_UPDATE")
    eq(sent[1], "A"); eq(sent[2] and sent[2]:sub(1, 1), "S")
end)

T.test_party_ask_received_in_combat_answers_with_snapshot_after_regen = wrap(function()
    local _, QP, sent, c = party()
    instantTimer()
    QP.Flush() -- first snapshot done, deltas from now
    local n = #sent
    c.combat(true)
    eq(QP.OnMessage("Alice-Realm", "A", {}, "Player-1-A"), true)
    eq(#sent, n)
    c.combat(false)
    QP.OnEvent("PLAYER_REGEN_ENABLED")
    eq(sent[n + 1] and sent[n + 1]:sub(1, 1), "S", "a snapshot, not a delta")
end)

T.test_party_asks_answered_once_per_2s = wrap(function()
    local _, QP, sent = party()
    local t = 100
    _G.GetTime = function() return t end
    QP.OnMessage("Alice-Realm", "A", {}, "Player-1-A")
    local n = #sent
    QP.OnMessage("Alice-Realm", "A", {}, "Player-1-A")
    eq(#sent, n, "second ask inside 2 s is not answered")
    t = 103
    QP.OnMessage("Alice-Realm", "A", {}, "Player-1-A")
    eq(#sent, n + 1)
end)

T.test_readlog_secret_counts_are_not_read = wrap(function()
    local _, QP = load()
    _G.issecretvalue = function(v) return v == 777 end
    _G.C_QuestLog = { GetNumQuestLogEntries = function() return 1 end, GetInfo = function() return { questID = 5 } end,
        GetQuestObjectives = function() return { { numFulfilled = 777, numRequired = 3, type = "monster" } } end,
        IsComplete = function() return false end, IsFailed = function() return false end }
    local o = QP.ReadLog()[5].objectives[1]
    eq(o.have, 0); eq(o.finished, false)
end)

T.test_comm_kind_registered_group_lane_and_tools = wrap(function()
    local ns = load()
    local TL = ns.Tools
    for _, n in ipairs({ "qpins.state", "qpins.set", "qpins.hide", "qpins.unhide_all" }) do assert(TL.reg[n], n .. " registered") end
    eq(TL.reg["qpins.state"].kind, "read"); eq(TL.reg["qpins.set"].kind, "action")
    local r = TL.reg["qpins.set"].run({ key = "objectives", on = true })
    eq(_G.TorporSimDB.settings.qpins.objectives, true)
    eq(TL.reg["qpins.state"].run({}).objectives, true)
    assert(not pcall(TL.reg["qpins.set"].run, { key = "bogus", on = true }), "unknown switch refused")
    _G.TorporSimDB.comms.consent.qparty = nil
    TL.reg["qpins.set"].run({ key = "party", on = true })
    eq(_G.TorporSimDB.comms.consent.qparty, nil, "the party switch never turns consent on by itself")
end)
return T
