-- F227 (spec naowh-party-quests.md sections 4.1, 5, 9): party quest grid. Pure model + party lane messages, fake group, fake quest log,
-- fake Comm. Share all / ask to share / auto-accept / pick-up route are other rows (F228, F235 ...) and not tested here.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ME, PAT, QUINN = "Player-1-ME", "Player-9-P", "Player-9-Q"
local sent, timers, combat, lockdown, now, log, done, complete, onq, units

local function instData(many)
    local q = {
        { id = 100, n = "Pickup Me", lv = 10, npc = "Giver" },
        { id = 101, n = "Needs First", lv = 10, npc = "Giver", pre = { 100 } },
        { id = 102, n = "In My Log", lv = 10, npc = "Giver" },
        { id = 103, n = "Ready One", lv = 10, npc = "Giver" },
        { id = 104, n = "Done One", lv = 10, npc = "Giver" },
        { id = 105, n = "Mage Only", lv = 10, npc = "Giver", cls = { "MAGE" } },
        { id = 106, n = "Too High", lv = 40, npc = "Giver" },
    }
    if many then q = {}; for i = 1, many do q[i] = { id = 1000 + i, n = "Quest " .. i, lv = 10, npc = "G" } end end
    return { { n = "Hall of Thanes", lv = "13-20", q = q }, { n = "Other Place", lv = "20-30", q = { { id = 200, n = "Elsewhere", lv = 20, npc = "X" } } } }
end

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    sent, timers, combat, lockdown, now = {}, {}, false, false, 1000
    log, done, complete, onq = { [102] = true, [103] = true, [200] = true }, { [104] = true }, { [103] = true }, {}
    units = { party1 = { "Pat", PAT }, party2 = { "Quinn", QUINN } }
    _G.TorporSimDB = { settings = { partyQuestGrid = o.off ~= true }, comms = { consent = o.unanswered and {} or { partyquests = o.noConsent ~= true } } }
    _G.InCombatLockdown = function() return combat end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return lockdown end }
    _G.C_Timer = { After = function(s, f) timers[#timers + 1] = { s = s, f = f } end }
    _G.IsInGroup = function() return next(units) ~= nil end
    _G.IsInRaid = function() return false end
    _G.GetNumSubgroupMembers = function() local n = 0; for _ in pairs(units) do n = n + 1 end return n end
    _G.GetNumGroupMembers = function() return _G.GetNumSubgroupMembers() + 1 end
    _G.UnitGUID = function(u) if u == "player" then return ME end local r = units[u]; return r and r[2] end
    _G.UnitName = function(u) if u == "player" then return "Me" end local r = units[u]; return r and r[1] end
    _G.UnitExists = function(u) return u == "player" or units[u] ~= nil end
    _G.UnitIsConnected = function() return true end
    _G.UnitLevel = function() return 16 end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.C_QuestLog = {
        IsQuestFlaggedCompleted = function(id) return done[id] == true end,
        GetLogIndexForQuestID = function(id) return log[id] and 1 or nil end,
        IsComplete = function(id) return complete[id] == true end,
        IsUnitOnQuest = function(u, id) return onq[u] and onq[u][id] or false end,
    }
    local ns = Mock.load("Json", "Settings", "Tools", "Codec", "GuildData", "Journal", "Consent", "PartyQuests")
    local insts = instData(o.many)
    ns.GD.Data = function() return { inst = insts } end
    ns.Comm = { SendGroup = function(kind, body) sent[#sent + 1] = { kind = kind, body = body }; return "mid" end, Register = function() end }
    local PQ = ns.PartyQuests
    PQ.Now = function() return now end
    return ns, PQ, insts[1]
end
-- the globals setup() replaces are put back after every test: later test files (personal, phase1, skin) must not see this fake group
local TOUCHED = { "print", "InCombatLockdown", "C_ChatInfo", "C_Timer", "IsInGroup", "IsInRaid", "GetNumSubgroupMembers", "GetNumGroupMembers", "UnitGUID",
    "UnitName", "UnitExists", "UnitIsConnected", "UnitLevel", "UnitClass", "C_QuestLog", "TorporSimDB" }
local function restoring(fn)
    return function()
        local saved = {}
        for _, k in ipairs(TOUCHED) do saved[k] = _G[k] end
        local ok, err = pcall(fn)
        for _, k in ipairs(TOUCHED) do _G[k] = saved[k] end
        if not ok then error(err, 0) end
    end
end
local function fire(i) local t = table.remove(timers, i or 1); if t then t.f() end return t end

function T.test_grid_answer_lists_states_for_that_dungeon_only()
    local _, PQ = setup()
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 1, "one answer")
    eq(sent[1].kind, "Y")
    eq(sent[1].body, "r;" .. PAT .. ";" .. ME .. ";hall of thanes;1/1;p100,o102,r103,d104", "states of Hall of Thanes only, none for 101 105 106")
    assert(not sent[1].body:find("200", 1, true), "the other dungeon's quest stays home")
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";nowhere", nil, PAT)
    eq(#sent, 1, "an unknown dungeon is not answered")
end

function T.test_grid_ask_from_non_member_or_spoofed_guid_ignored()
    local _, PQ = setup()
    PQ.OnMessage("Zed-Realm", "a;Player-7-Z;hall of thanes", nil, "Player-7-Z")
    eq(#sent, 0, "not in the party")
    PQ.OnMessage("Pat-Realm", "a;" .. QUINN .. ";hall of thanes", nil, PAT)
    eq(#sent, 0, "claimed GUID does not match the chat sender")
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, nil)
    eq(#sent, 0, "no verified sender GUID")
    local _, PQ2 = setup({ noConsent = true })
    PQ2.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 0, "no consent: nothing shared")
    local _, PQ3 = setup({ off = true })
    PQ3.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 0, "setting off: nothing shared")
end

function T.test_answer_never_in_combat_or_lockdown_and_rate_limited()
    local _, PQ = setup()
    combat = true
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 0, "never in combat")
    combat = false; lockdown = true
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 0, "never in chat lockdown")
    lockdown = false
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 1, "same asker, same dungeon: once per 2 s")
    now = now + 2.1
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 2, "after 2 s again")
    PQ.OnMessage("Quinn-Realm", "a;" .. QUINN .. ";hall of thanes", nil, QUINN)
    eq(#sent, 3, "another asker has its own window")
end

function T.test_nothing_to_report_sends_single_none_marker()
    local _, PQ = setup()
    log, done = {}, {}
    _G.UnitLevel = function() return 1 end
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    eq(#sent, 1)
    eq(sent[1].body, "r;" .. PAT .. ";" .. ME .. ";hall of thanes;1/1;-", "nothing to report: one marker")
end

function T.test_long_answer_split_under_250_and_part1_marked()
    local ns, PQ = setup({ many = 120 })
    for i = 1, 120 do log[1000 + i] = true end
    PQ.OnMessage("Pat-Realm", "a;" .. PAT .. ";hall of thanes", nil, PAT)
    assert(#sent >= 2 and #sent <= 8, "split into 2..8 parts, got " .. #sent)
    local seen = 0
    for i, s in ipairs(sent) do
        local frame = ns.Codec.Frames("Y", "abcd1234", s.body)
        assert(frame, "frames")
        assert(#frame[1] <= 250, "part " .. i .. " is " .. #frame[1] .. " bytes")
        eq(#frame, 1, "one frame per part")
        assert(s.body:find(";" .. i .. "/" .. #sent .. ";", 1, true), "part number " .. i .. " of " .. #sent .. ": " .. s.body)
        for _ in s.body:gmatch("o%d+") do seen = seen + 1 end
    end
    eq(seen, 120, "every code once")
end

function T.test_part1_replaces_part2_adds()
    local _, PQ, inst = setup()
    local function ans(part, codes) PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;" .. part .. ";" .. codes, nil, PAT) end
    ans("1/2", "o100")
    ans("2/2", "r101")
    local g = PQ.Grid(inst)
    local col
    for i, m in ipairs(g.members) do if m.guid == PAT then col = i end end
    eq(g.rows[1].cells[col], "on"); eq(g.rows[2].cells[col], "ready", "part 2 added")
    ans("1/1", "d102")
    g = PQ.Grid(inst)
    eq(g.rows[1].cells[col], "not", "a new part 1 starts over"); eq(g.rows[3].cells[col], "done")
    ans("3/3", "o100")
    eq(PQ.Grid(inst).rows[1].cells[col], "not", "part 3 without a part 2 of that run adds nothing")
end

function T.test_bad_letter_or_over_200_drops_member_state()
    local _, PQ, inst = setup()
    local function ans(part, codes) PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;" .. part .. ";" .. codes, nil, PAT) end
    local function cell() local g = PQ.Grid(inst); for i, m in ipairs(g.members) do if m.guid == PAT then return g.rows[1].cells[i] end end end
    ans("1/1", "o100"); eq(cell(), "on")
    ans("1/1", "o100,x101"); eq(cell(), "unknown", "unknown letter: whole member state dropped")
    ans("1/1", "o100"); eq(cell(), "on")
    for part = 1, 8 do -- 8 parts of 26 codes = 208 codes: over the cap at the last part
        local codes = {}
        for i = 1, 26 do codes[i] = "o" .. (2000 + part * 100 + i) end
        ans(part .. "/8", table.concat(codes, ","))
        if part == 1 then eq(cell(), "unknown", "part 1 of 8: quest 100 may still come in a later part") end
    end
    eq(cell(), "unknown", "over 200 codes: dropped")
    ans("1/1", "o100"); eq(cell(), "on")
    ans("1/9", "o100"); eq(cell(), "unknown", "9 parts: dropped")
    ans("1/1", "o100"); eq(cell(), "on")
    ans("1/1", "o10x"); eq(cell(), "unknown", "damaged code: dropped")
end

function T.test_answer_for_someone_else_or_wrong_sender_ignored()
    local _, PQ, inst = setup()
    PQ.OnMessage("Pat-Realm", "r;" .. QUINN .. ";" .. PAT .. ";hall of thanes;1/1;o100", nil, PAT)
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. QUINN .. ";hall of thanes;1/1;o100", nil, PAT)
    PQ.OnMessage("Zed-Realm", "r;" .. ME .. ";Player-7-Z;hall of thanes;1/1;o100", nil, "Player-7-Z")
    local g = PQ.Grid(inst)
    for i, m in ipairs(g.members) do if not m.me then eq(g.rows[1].cells[i], "unknown", m.guid) end end
end

function T.test_member_without_addon_shows_game_on_quest_else_unknown()
    local _, PQ, inst = setup()
    onq.party2 = { [102] = true }
    local g = PQ.Grid(inst)
    eq(g.members[1].me, true); eq(g.members[2].guid, PAT); eq(g.members[3].guid, QUINN)
    local rowOf = {}
    for i, r in ipairs(g.rows) do rowOf[r.id] = i end
    eq(g.rows[rowOf[102]].cells[3], "on", "the game says Quinn is on it")
    eq(g.rows[rowOf[100]].cells[3], "unknown", "no answer, no game answer: unknown")
    eq(g.rows[rowOf[102]].cells[1], "on", "me: from my own log")
    eq(g.rows[rowOf[103]].cells[1], "ready"); eq(g.rows[rowOf[104]].cells[1], "done"); eq(g.rows[rowOf[100]].cells[1], "pick")
    eq(g.rows[rowOf[101]].cells[1], "not", "needs 100 first")
end

function T.test_live_on_quest_beats_stale_can_pick_up()
    local _, PQ, inst = setup()
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/1;p100,p101", nil, PAT)
    onq.party1 = { [100] = true }
    local g = PQ.Grid(inst)
    eq(g.rows[1].cells[2], "on", "live beats stale")
    eq(g.rows[2].cells[2], "pick", "the other stays what they said")
    eq(g.rows[3].cells[2], "not", "fresh answer, quest not listed: not for them")
end

function T.test_stale_answer_is_unknown_and_secret_or_missing_api_safe()
    local _, PQ, inst = setup()
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/1;o100", nil, PAT)
    now = now + 601
    eq(PQ.Grid(inst).rows[1].cells[2], "unknown", "older than 10 minutes")
    _G.C_QuestLog.IsUnitOnQuest = nil
    eq(PQ.Grid(inst).rows[1].cells[3], "unknown", "no IsUnitOnQuest on this client")
    _G.C_QuestLog.IsUnitOnQuest = function() return Mock.SECRET end
    eq(PQ.Grid(inst).rows[1].cells[3], "unknown", "a secret answer is unknown")
    _G.C_QuestLog.IsUnitOnQuest = function() error("boom") end
    eq(PQ.Grid(inst).rows[1].cells[3], "unknown", "an erroring call is unknown")
    combat = true
    _G.C_QuestLog.IsUnitOnQuest = function() return true end
    eq(PQ.Grid(inst).rows[1].cells[3], "unknown", "no live reads in combat")
end

function T.test_share_hint_when_i_have_it_and_someone_can_pick_up()
    local _, PQ, inst = setup()
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/1;p102,p100", nil, PAT)
    local g = PQ.Grid(inst)
    eq(g.rows[3].share, true, "102 is in my log and Pat can pick it up")
    eq(g.rows[1].share, nil, "100 is not in my log")
end

function T.test_ask_group_when_drawn_with_limits()
    local _, PQ, inst = setup()
    eq(PQ.OnGridDrawn(inst), true)
    eq(#sent, 1); eq(sent[1].body, "a;" .. ME .. ";hall of thanes")
    PQ.OnGridDrawn(inst)
    eq(#sent, 1, "a redraw inside a second does not ask again")
    combat = true
    now = now + 5
    eq(PQ.OnGridDrawn(inst), nil, "never in combat"); eq(#sent, 1)
    combat = false; lockdown = true
    eq(PQ.OnGridDrawn(inst), nil, "never in chat lockdown"); eq(#sent, 1)
    lockdown = false
    eq(PQ.OnGridDrawn(inst), true, "a refused ask is retried on the next trigger"); eq(#sent, 2)
    units = {}
    now = now + 5
    eq(PQ.OnGridDrawn(inst), nil, "solo: nobody to ask")
    local _, PQ2, inst2 = setup({ noConsent = true })
    eq(PQ2.OnGridDrawn(inst2), nil, "no consent: no ask"); eq(#sent, 0)
end

function T.test_reask_1s_after_log_change_only_while_grid_recent()
    local ns, PQ, inst = setup()
    PQ.Sync()
    PQ.OnGridDrawn(inst)
    eq(#sent, 1)
    now = now + 3
    PQ.OnEvent("UNIT_QUEST_LOG_CHANGED", "party1")
    PQ.OnEvent("UNIT_QUEST_LOG_CHANGED", "party2")
    eq(#timers, 1, "coalesced to one timer"); eq(timers[1].s, 1)
    fire()
    eq(#sent, 2, "re-asked once")
    now = now + 301
    PQ.OnEvent("UNIT_QUEST_LOG_CHANGED", "party1")
    eq(#timers, 0, "the grid was not drawn in the last 5 minutes")
    PQ.OnGridDrawn(inst)
    now = now + 3
    units.party3 = { "Rae", "Player-9-R" }
    PQ.OnEvent("GROUP_ROSTER_UPDATE")
    eq(#timers, 1, "a roster change that adds someone we have no state for")
    ns.PartyQuests.Wipe()
end

function T.test_off_means_no_listeners()
    local regs = {}
    local frame = setmetatable({}, { __index = function(t, k)
        if k == "RegisterEvent" then return function(_, e) regs[e] = true end end
        if k == "UnregisterEvent" then return function(_, e) regs[e] = nil end end
        return function() end
    end })
    local ns, PQ, inst = setup({ off = true })
    PQ.frame = frame
    PQ.Sync()
    eq(next(regs), nil, "off: no event registered")
    _G.TorporSimDB.settings.partyQuestGrid = true
    PQ.Sync()
    assert(regs.UNIT_QUEST_LOG_CHANGED and regs.GROUP_ROSTER_UPDATE, "on and grouped: listening")
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/1;o100", nil, PAT)
    eq(PQ.Grid(inst).rows[1].cells[2], "on")
    _G.TorporSimDB.settings.partyQuestGrid = false
    PQ.Sync()
    eq(next(regs), nil, "turned off: listeners gone")
    eq(PQ.Grid(inst).rows[1].cells[2], "unknown", "turned off: state wiped")
    _G.TorporSimDB.settings.partyQuestGrid = true
    units = {}
    PQ.Sync()
    eq(regs.UNIT_QUEST_LOG_CHANGED, nil, "solo: no quest-log listener")
    assert(ns)
end

function T.test_comm_handler_registered_on_party_lane_with_consent()
    local reg
    local ns = setup()
    local ns2 = {}
    ns2.Codec = ns.Codec
    ns2.Comm = { Register = function(...) reg = { ... } end }
    ns2.Settings, ns2.Consent, ns2.Journal, ns2.GD, ns2.Tools = ns.Settings, ns.Consent, ns.Journal, ns.GD, nil
    assert(loadfile(Mock.addon_dir .. "/PartyQuests.lua"))("TorporSim", ns2)
    eq(reg[1], "Y"); eq(reg[3], "partyquests", "needs the consent key")
    eq(reg[5] and reg[5].group, true, "party lane")
    eq(ns2.Codec.MAX_CHUNKS.Y, 1)
end

function T.test_consent_question_exists_default_no()
    local ns = setup({ noConsent = true })
    assert(ns.Consent.TEXT.partyquests and ns.Consent.TEXT.partyquests:find("party", 1, true))
    eq(ns.Consent.Get("partyquests"), false)
    eq(ns.Settings.Get("partyQuestGrid"), true, "this test's DB has it on")
    _G.TorporSimDB = {}
    eq(ns.Settings.Get("partyQuestGrid"), false, "setting default off")
end

function T.test_john_tool_counts_only_no_names()
    local ns = setup()
    local PQ = ns.PartyQuests
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/1;p100,o102", nil, PAT)
    local res = ns.Tools.Call("party.quest_grid", { dungeon = "Hall of Thanes" })
    assert(res.ok, tostring(res.err))
    local out = res.r
    eq(out.members, 3); eq(out.canPick, 2, "Pat 100 and me 100")
    local j = ns.Json.encode(out)
    assert(#j <= ns.Tools.RESULT_MAX, "fits a John result: " .. #j)
    assert(not j:find("Pat", 1, true) and not j:find("Quinn", 1, true) and not j:find("Player-", 1, true), "no member names or GUIDs: " .. j)
    local def
    for _, d in ipairs(ns.Tools.List()) do if d.name == "party.quest_grid" then def = d end end
    eq(def.kind, "read")
    local ask = ns.Tools.Call("party.ask_grid", { dungeon = "Hall of Thanes" })
    assert(ask.ok and #sent == 1 and sent[1].body == "a;" .. ME .. ";hall of thanes", "ask tool sends the ask")
end

function T.test_incomplete_answer_shows_unknown_for_quests_not_yet_received()
    local _, PQ, inst = setup()
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/2;o100", nil, PAT)
    local g = PQ.Grid(inst)
    eq(g.rows[1].cells[2], "on", "in part 1"); eq(g.rows[2].cells[2], "unknown", "101 may be in part 2")
    onq.party1 = { [101] = true }
    eq(PQ.Grid(inst).rows[2].cells[2], "on", "a live on-it still shows")
    onq.party1 = nil
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;2/2;r103", nil, PAT)
    g = PQ.Grid(inst)
    eq(g.rows[2].cells[2], "not", "all parts in: not for them"); eq(g.rows[4].cells[2], "ready")
end

function T.test_consent_asked_again_from_the_grid_throttled_and_never_after_a_no()
    local ns, PQ, inst = setup({ unanswered = true })
    local asks = 0
    ns.Consent.Ask = function(k) eq(k, "partyquests"); asks = asks + 1; return true end
    PQ.OnGridDrawn(inst); PQ.OnGridDrawn(inst)
    eq(asks, 1, "once, throttled")
    now = now + 31
    PQ.OnGridDrawn(inst)
    eq(asks, 2, "asked again later (it could not be asked in combat or an instance before)")
    local ns2, PQ2, inst2 = setup({ noConsent = true })
    local n2 = 0
    ns2.Consent.Ask = function() n2 = n2 + 1 end
    PQ2.OnGridDrawn(inst2)
    eq(n2, 0, "answered No: never asked again")
    local ns3, PQ3, inst3 = setup({ unanswered = true, off = true })
    local n3 = 0
    ns3.Consent.Ask = function() n3 = n3 + 1 end
    PQ3.OnGridDrawn(inst3)
    eq(n3, 0, "setting off: no question")
end

function T.test_secret_body_ignored_and_answer_redraw_coalesced()
    local ns, PQ, inst = setup()
    PQ.OnMessage("Pat-Realm", Mock.SECRET, nil, PAT)
    eq(#sent, 0)
    local refreshes = 0
    ns.JournalView = { Refresh = function() refreshes = refreshes + 1 end }
    PQ.OnGridDrawn(inst)
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/2;o100", nil, PAT)
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;2/2;o101", nil, PAT)
    eq(#timers, 1, "one redraw timer"); eq(timers[1].s, 0.2)
    eq(refreshes, 0)
    fire()
    eq(refreshes, 1, "one redraw")
end

function T.test_live_read_only_when_needed()
    local _, PQ, inst = setup()
    local calls = 0
    _G.C_QuestLog.IsUnitOnQuest = function() calls = calls + 1; return false end
    PQ.OnMessage("Pat-Realm", "r;" .. ME .. ";" .. PAT .. ";hall of thanes;1/1;o100,r101,d102", nil, PAT)
    calls = 0
    local g = PQ.Grid(inst)
    eq(g.rows[1].cells[2], "on")
    eq(calls, 3 + #g.rows, "Pat: only the 3 quests his answer does not settle; Quinn (no answer): one per quest")
end

function T.test_dungeon_keys_are_unique_and_short()
    local names = { "Ragefire Chasm", "The Deadmines", "Wailing Caverns", "Shadowfang Keep", "Blackfathom Deeps", "The Stockade", "Gnomeregan",
        "Razorfen Kraul", "Razorfen Downs", "Scarlet Monastery: Graveyard", "Scarlet Monastery: Library", "Scarlet Monastery: Armory",
        "Scarlet Monastery: Cathedral", "Uldaman", "Zul'Farrak", "Maraudon: Orange Crystals", "Maraudon: Purple Crystals", "Maraudon: Poison Falls",
        "Temple of Atal'Hakkar", "Blackrock Depths: Detention Block", "Blackrock Depths: Upper City", "Lower Blackrock Spire", "Upper Blackrock Spire",
        "Dire Maul: Eldre'Thalas", "Dire Maul: Capital Gardens", "Dire Maul: Warpwood Quarter", "Dire Maul: Gordok Commons", "Scholomance", "Stratholme: Service Entrance",
        "Stratholme: Main Gate", "Hall of Thanes" }
    local _, PQ = setup()
    local seen = {}
    for _, n in ipairs(names) do
        local k = PQ.Key(n)
        assert(#k >= 1 and #k <= 30 and not k:find("[;|]"), n .. " -> " .. k)
        assert(not seen[k], "collision: " .. n .. " and " .. tostring(seen[k]))
        seen[k] = n
    end
end

for k, v in pairs(T) do if k:find("^test_") then T[k] = restoring(v) end end
return T
