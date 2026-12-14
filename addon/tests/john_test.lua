-- John.lua: /john snapshot -> strip payload (sid|qid|json, see strip_test.lua for the picture), the inbox reader (slots, missing addons),
-- voice slots (Voice/slotNN.ogg played once) and the text-to-speech hook.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local sent, printed, loaded, filters, timers, speak, now

local function setup(o)
    o = o or {}
    Mock.reset()
    sent, printed, loaded, filters, timers, speak = {}, {}, {}, {}, {}, {}
    now = 1700000000
    _G.print = function(s) printed[#printed + 1] = tostring(s) end
    _G.time = function() return now end
    _G.SendChatMessage = function(msg, kind, lang, target) sent[#sent + 1] = { msg = msg, kind = kind, target = target } end
    _G.ChatFrame_AddMessageEventFilter = function(ev, fn) filters[ev] = fn end
    _G.GetZoneText, _G.GetRealZoneText, _G.GetSubZoneText = function() return "Redridge Mountains" end, function() return "Redridge Mountains" end, function() return "Lakeshire" end
    _G.IsInInstance = function() return false, "none" end
    _G.GetMoney = function() return 123456 end
    _G.UnitXP, _G.UnitXPMax, _G.GetXPExhaustion = function() return 500 end, function() return 1000 end, function() return 250 end
    _G.UnitHealth, _G.UnitHealthMax = function() return 80 end, function() return 100 end
    _G.UnitExists = function(u) return u == "target" end
    _G.UnitClassification = function() return "elite" end
    _G.GetNumGroupMembers = function() return 0 end
    _G.IsInGroup = function() return false end
    _G.UnitName = function(u) if u == "target" then return "Defias Thug" end return o.name or "Torpor" end
    _G.UnitLevel = function(u) if u == "target" then return 14 end return 60 end
    _G.UnitAffectingCombat = function() return false end
    _G.C_Map = { GetBestMapForUnit = function() return 1433 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.3012, 0.4456 end } end }
    _G.C_QuestLog = { GetNumQuestLogEntries = function() return 3, 2 end,
        GetInfo = function(i) return ({ { title = "Redridge", isHeader = true }, { title = "Murloc Poachers", questID = 11, isComplete = false },
            { title = "Encroaching Gnolls", questID = 12, isComplete = true } })[i] end,
        GetQuestObjectives = function(q) if q == 11 then return { { text = "Murloc Raider slain: 3/8", finished = false, numFulfilled = 3, numRequired = 8 } } end return {} end }
    _G.C_Container = { GetContainerNumFreeSlots = function() return 3, 0 end, GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
        GetContainerItemLink = function(_, s) return s == 1 and "|cffffffff|Hitem:2589:0|h[Linen Cloth]|h|r" or nil end,
        GetContainerItemInfo = function() return { stackCount = 17 } end }
    _G.NUM_BAG_SLOTS = 0
    _G.C_Timer = { After = function(d, fn) timers[#timers + 1] = { d = d, fn = fn } end }
    _G.C_AddOns, _G.LoadAddOn, _G.IsAddOnLoaded = nil, nil, nil
    _G.StaticPopup_Show = nil -- no popup API unless a test adds one (groups_test leaves its fake behind)
    _G.C_AddOns = { LoadAddOn = function(name)
        loaded[#loaded + 1] = name
        if o.loadError then error("boom") end
        local n = tonumber(name:match("(%d+)$"))
        if o.missing or (o.maxSlot and n > o.maxSlot) then return nil, "MISSING" end
        local v = o.slots and o.slots[n]
        _G[string.format("TorporSimInbox%02d", n)] = v
        return true
    end, IsAddOnLoaded = function(name) for _, l in ipairs(loaded) do if l == name then return true end end return false end,
        GetAddOnMetadata = o.meta and function(name, field) if o.meta == "boom" then error("boom") end
            assert(name == "TorporSim_Inbox01" and field == "X-TorporSync-Reads"); return o.meta end or nil }
    _G.C_VoiceChat = nil
    _G.SlashCmdList = {}
    local ns = Mock.load("Json", "Settings", "Ed25519", "Export", "Import", "Attune", "Way", "Guide", "Strip", "Zones", "Marks", "Tools", "John")
    return ns
end

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print = p
    for _, k in ipairs({ "SendChatMessage", "ChatFrame_AddMessageEventFilter", "PlaySoundFile", "C_AddOns", "C_VoiceChat", "C_Container", "C_QuestLog", "C_Map", "C_Timer", "UnitGUID" }) do _G[k] = nil end
    assert(ok, err)
end end

local function unpack3(payload)
    local sid, qid, json = payload:match("^(%w+)|(%w+)|(.*)$")
    return sid, qid, json
end

-- review wave 9 (F135): the site's raid GPU yield reads snap.raid; the addon must send it, only inside a raid instance
T.test_snapshot_flags_raid_instance_for_the_gpu_yield = wrap(function()
    local ns = setup()
    local J = ns.John
    assert(J.Snapshot("where am I").raid == nil, "no flag outside an instance")
    _G.IsInInstance = function() return true, "party" end
    assert(J.Snapshot("where am I").raid == nil, "an ordinary dungeon never yields")
    _G.IsInInstance = function() return true, "raid" end
    eq(J.Snapshot("where am I").raid, true)
end)

T.test_pack_payload_carries_sid_qid_and_snapshot = wrap(function()
    local ns = setup()
    local J = ns.John
    local snap = J.Snapshot("where do I get linen cloth for a bandage?")
    local payload, json = J.Pack("sess1234", "q0001", snap, 2000)
    local sid, qid, body = unpack3(payload)
    eq(sid, "sess1234"); eq(qid, "q0001"); eq(body, json)
    local t = ns.JsonDecode(body)
    eq(t.q, "where do I get linen cloth for a bandage?"); eq(t.zone, "Redridge Mountains"); eq(t.subzone, "Lakeshire")
    eq(t.x, 30.1); eq(t.y, 44.6); eq(t.level, 60); eq(t.gold, 12); eq(t.free, 3)
    assert(t.target:find("Defias Thug", 1, true) and t.target:find("elite", 1, true), t.target)
    assert(t.quests[1]:find("Murloc Poachers", 1, true) and t.quests[1]:find("3/8", 1, true), t.quests[1])
    assert(t.quests[2]:find("ready", 1, true), t.quests[2])
    eq(t.items["Linen Cloth"], 17, "item named in the question")
end)

T.test_snapshot_trimmed_to_the_budget_keeps_the_question = wrap(function()
    local ns = setup()
    local J = ns.John
    _G.C_QuestLog.GetNumQuestLogEntries = function() return 30, 30 end
    _G.C_QuestLog.GetInfo = function(i) return { title = "A very long quest title number " .. i, questID = 100 + i } end
    _G.C_QuestLog.GetQuestObjectives = function() return { { text = "Some long objective text that goes on and on: 3/8", numFulfilled = 3, numRequired = 8 },
        { text = "Another objective with quite some words in it: 1/2", numFulfilled = 1, numRequired = 2 } } end
    local snap = J.Snapshot(("how do I do this? "):rep(20))
    local payload = J.Pack("sess1234", "q0002", snap, 500)
    assert(payload and #payload <= 500, payload and #payload)
    local t = ns.JsonDecode(select(3, unpack3(payload)))
    assert(t.q and #t.q >= 20, "question kept")
    assert(t.zone == "Redridge Mountains", "location kept")
    assert(#(t.quests or {}) < 5, "quests trimmed first")
    assert(J.Pack("sess1234", "q0003", { q = "hi" }, 500))
    eq(J.Pack("sess1234", "q0003", snap, 30), nil, "too small a budget")
end)

T.test_links_in_the_question_become_plain_text_and_snapshot_links = wrap(function()
    local ns = setup()
    local J = ns.John
    local plain, links = J.Links("where should i go for |cffffff00|Hquest:96125:0|h[In Need of Relief]|h|r ?")
    eq(plain, "where should i go for [In Need of Relief]?"); eq(#links, 1)
    eq(links[1].t, "quest"); eq(links[1].id, 96125); eq(links[1].n, "In Need of Relief")
    plain, links = J.Links("|cff1eff00|Hitem:2589::::::::40:::::|h[Linen Cloth]|h|r and |cff71d5ff|Hspell:1459|h[Arcane Intellect]|h|r |TInterface\\Icons\\x:16|t ok")
    eq(plain, "[Linen Cloth] and [Arcane Intellect] ok"); eq(links[1].id, 2589); eq(links[2].t, "spell")
    plain, links = J.Links("a |cffaaaaaa|cffffff00|Hquest:5:1|h[Nested]|h|r|r b || c ||cff123456 d|r")
    eq(plain, "a [Nested] b | c |cff123456 d"); eq(#links, 1); eq(links[1].id, 5)
    local raw = {}
    for i = 1, 6 do raw[i] = "|Hitem:" .. i .. "|h[Item " .. i .. "]|h" end
    plain, links = J.Links(table.concat(raw, " "))
    eq(#links, 5, "max 5 links"); eq(links[5].id, 5)
    _, links = J.Links("|Hquest:7|h[" .. ("x"):rep(100) .. "]|h |Hquest:7|h[again]|h")
    eq(#links, 1, "no repeats"); eq(#links[1].n, 60, "names cut to 60")
    local snap = J.Snapshot("where is |cffffff00|Hquest:96125:0|h[In Need of Relief]|h|r ?")
    eq(snap.q, "where is [In Need of Relief]?"); eq(snap.links[1].id, 96125)
    local full = J.Pack("sess1234", "q0009", snap, 2000)
    local small = J.Pack("sess1234", "q0009", snap, #full - 1)
    local ts = ns.JsonDecode(select(3, unpack3(small)))
    assert(#small < #full and ts.links and ts.links[1].id == 96125 and ts.q == snap.q, "smaller fields go before the links")
    local tiny = J.Pack("sess1234", "q0009", { q = snap.q, links = snap.links, zone = "Z" }, 120)
    assert(tiny and #tiny <= 120 and ns.JsonDecode(select(3, unpack3(tiny))).q, "the budget holds with links")
    local got = {}
    ns.Strip.Send = function(p) got[#got + 1] = p end
    assert(J.Send("what is |cffffff00|Hquest:96125:0|h[In Need of Relief]|h|r"))
    local t = ns.JsonDecode(select(3, unpack3(got[1])))
    eq(t.q, "what is [In Need of Relief]"); eq(t.links[1].t, "quest"); eq(t.links[1].id, 96125)
end)

T.test_send_queues_a_strip_and_remembers_pending = wrap(function()
    local ns = setup()
    local J = ns.John
    local got = {}
    ns.Strip.Send = function(p) got[#got + 1] = p end
    assert(J.Send("what is my next quest?"))
    eq(#got, 1); assert(got[1]:find("^(%w+)|%w%w%w%w%w%w0001|{"), got[1])
    eq(J.PendingCount(), 1)
    eq(J.Send("   "), false, "empty question: nothing sent")
    eq(#got, 1); eq(J.PendingCount(), 1)
    eq(#sent, 0, "nothing goes through chat any more")
end)

T.test_spinner_turns_while_waiting_and_resets_when_idle = wrap(function()
    local ns = setup()
    local J = ns.John
    local a, on = J.Spin()
    eq(a, 0); eq(on, false)
    ns.Strip.Send = function() end
    assert(J.Send("what is my next quest?"))
    local a1, on1 = J.Spin(); local a2 = J.Spin()
    eq(on1, true); assert(a1 > 0 and a2 > a1, "rotates a step per repaint")
end)

T.test_too_long_question_is_shortened_with_a_message = wrap(function()
    local ns = setup()
    local J = ns.John
    local got = {}
    ns.Strip.Send = function(p) got[#got + 1] = p end
    ns.Strip.Capacity = function() return 300 end
    assert(J.Send(("tell me about linen cloth "):rep(40)))
    assert(#got[1] <= 300, #got[1])
    assert(got[1]:find('"ib":1', 1, true) and got[1]:find('"ts":' .. now, 1, true), "the read schedule is never trimmed away: " .. got[1])
    local said = table.concat(printed, "\n")
    assert(said:find("shortened", 1, true), said)
    printed = {}
    J.NewSession()
    assert(J.Send("short one"))
    assert(not table.concat(printed, "\n"):find("shortened", 1, true), "no message for a question that fits")
end)

T.test_inbox_slots_used_in_order_one_per_session = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    o.slots[1] = { id = "a1", ts = now + 5, text = "First answer" }
    o.slots[2] = { id = "a2", ts = now + 6, text = "Second answer" }
    local J = ns.John
    J.Send("q1")
    eq(J.PollOnce(), "answer"); eq(J.Used(), 1)
    J.Send("q2")
    eq(J.PollOnce(), "answer"); eq(J.Used(), 2)
    eq(loaded[1], "TorporSim_Inbox01"); eq(loaded[2], "TorporSim_Inbox02")
    local a = J.Answers()
    eq(#a, 2); eq(a[#a].text, "Second answer")
    eq(J.PendingCount(), 0)
    -- empty slot: consumed (an addon loads once), reported as empty
    J.Send("q3")
    eq(J.PollOnce(), "empty"); eq(J.Used(), 3)
    -- the same answer id is never shown twice
    o.slots[4] = { id = "a2", ts = now + 7, text = "dup" }
    eq(J.PollOnce(), "stale"); eq(#J.Answers(), 2)
end)

T.test_missing_inbox_addons_do_not_error = wrap(function()
    local ns = setup({ missing = true,  })
    local J = ns.John
    J.Send("q")
    eq(J.PollOnce(), "missing")
    eq(J.Used(), 0, "nothing consumed")
    eq(J.PollOnce(), "missing")
    assert(#loaded == 1, "does not retry a missing addon forever")
    local out = table.concat(printed, "\n")
    assert(out:find("TorporSync", 1, true), "tells the player once")
    -- LoadAddOn that raises
    local ns2 = setup({ loadError = true,  })
    ns2.John.Send("q")
    eq(ns2.John.PollOnce(), "missing")
    -- no LoadAddOn at all
    local ns3 = setup({  })
    _G.C_AddOns, _G.LoadAddOn = nil, nil
    ns3.John.Send("q")
    eq(ns3.John.PollOnce(), "missing")
end)

T.test_warns_at_50_and_stops_at_60 = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    for n = 1, 60 do o.slots[n] = { id = "id" .. n, ts = now + 1, text = "t" .. n } end
    local J = ns.John
    J.Send("q")
    for _ = 1, 49 do J.PollOnce() end
    local function warns() local c = 0 for _, p in ipairs(printed) do if p:find("/reload", 1, true) then c = c + 1 end end return c end
    eq(warns(), 0)
    J.PollOnce()
    eq(J.Used(), 50); eq(warns(), 1)
    for _ = 1, 10 do J.PollOnce() end
    eq(J.Used(), 60); eq(warns(), 2)
    eq(J.PollOnce(), "full")
    eq(#loaded, 60, "no 61st load")
    eq(J.Send("q again"), false, "nothing to read: not even asked")
    -- a new session starts at 01 again
    J.NewSession()
    eq(J.Used(), 0)
end)

T.test_same_question_id_as_last_session_is_still_shown = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    -- last session's q0001 was answered and remembered; this session numbers from q0001 again
    _G.TorporSimDB = _G.TorporSimDB or {}
    ns.John.Send("q")
    _G.TorporSimDB.john = { seen = { "oldsid:q0001", "q0001" }, log = {} }
    o.slots[1] = { id = "q0001", ts = now + 4, text = "fresh" }
    eq(ns.John.PollOnce(), "answer")
    eq(ns.John.Answers()[#ns.John.Answers()].text, "fresh")
end)

T.test_question_ids_differ_between_sessions = wrap(function()
    local ids = {}
    for i = 1, 2 do
        local ns = setup({ slots = {} })
        local got = {}
        ns.Strip.Send = function(p) got[#got + 1] = p end
        ns.John.Send("q")
        ids[i] = got[1]:match("^[^|]+|([^|]+)|")
        assert(ids[i] and #ids[i] >= 4 and #ids[i] <= 12 and not ids[i]:find("%W"), tostring(ids[i]))
    end
    assert(ids[1] ~= ids[2], "first question of two sessions: " .. ids[1])
end)

T.test_stale_answer_from_before_the_session_is_ignored = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    o.slots[1] = { id = "old", ts = now - 3600, text = "yesterday" }
    ns.John.Send("q")
    eq(ns.John.PollOnce(), "stale")
    eq(#ns.John.Answers(), 0)
end)

T.test_answer_with_guide_offers_it = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    local json = '{"title":"Linen run","steps":[{"t":"go","text":"Go to Lakeshire","zone":"Redridge Mountains","x":80.1,"y":14.6}]}'
    o.slots[1] = { id = "g1", ts = now + 2, text = "Head there.", guide = ns.PackString("TSIM-GUIDE1", json) }
    local J = ns.John
    J.Send("q")
    eq(J.PollOnce(), "answer")
    local a = J.Answers()[1]
    assert(a.guide and a.guideSteps == 1, "guide validated and offered")
    assert(J.StartGuide(), "start it")
    eq(ns.Guide.Active().title, "Linen run")
    -- a bad guide string is dropped, the answer stays
    o.slots[2] = { id = "g2", ts = now + 3, text = "No map.", guide = "TSIM-GUIDE1:!!!.00000000" }
    J.Send("q2")
    eq(J.PollOnce(), "answer")
    eq(J.Answers()[2].guide, nil)
end)

-- fire the pending timer after moving the game clock to its due time (the delay is relative to the clock when it was set)
local function fire() local t = table.remove(timers); now = now + t.d; t.fn() end

T.test_reads_follow_the_schedule_6_15_35_75_then_give_up = wrap(function()
    local ns = setup({ slots = {} })
    local J = ns.John
    local ts = now
    ns.Strip.Send = function() end
    assert(J.Send("q"))
    eq(#timers, 1); eq(timers[1].d, 3, "first read at ts+3")
    eq(#loaded, 0, "nothing is loaded before its time")
    fire(); eq(now, ts + 3); eq(#loaded, 1); eq(loaded[1], "TorporSim_Inbox01")
    eq(#timers, 1); eq(timers[1].d, 9, "second read at ts+12")
    fire(); eq(now, ts + 12); eq(loaded[2], "TorporSim_Inbox02"); eq(timers[1].d, 18, "third at ts+30")
    fire(); eq(now, ts + 30); eq(loaded[3], "TorporSim_Inbox03"); eq(timers[1].d, 45, "fourth at ts+75")
    fire(); eq(now, ts + 75); eq(loaded[4], "TorporSim_Inbox04")
    eq(#timers, 0, "no fifth read"); eq(J.Used(), 4, "the pointer advanced only for the 4 slots read")
    assert(table.concat(printed, "\n"):find("No answer from John", 1, true), "gives up with a message")
    eq(J.PendingCount(), 0)
    assert(J.Send("again"), "a new question is allowed after the last read")
end)

T.test_answer_in_a_later_slot_ends_the_waiting = wrap(function()
    local o = { slots = {} }
    local ns = setup(o)
    local J = ns.John
    ns.Strip.Send = function() end
    o.slots[2] = { id = "q0001", ts = now + 10, text = "model answer" }
    J.Send("q")
    fire(); eq(J.Used(), 1); eq(#J.Answers(), 0)
    fire(); eq(J.Used(), 2); eq(J.Answers()[1].text, "model answer")
    eq(#timers, 0, "no further reads"); eq(#loaded, 2, "slots 3 and 4 are never loaded")
    eq(J.PendingCount(), 0)
end)

T.test_one_question_in_flight_and_the_strip_carries_ib_and_ts = wrap(function()
    local o = { slots = {} }
    local ns = setup(o)
    local J = ns.John
    local got = {}
    ns.Strip.Send = function(p) got[#got + 1] = p end
    local ts = now
    assert(J.Send("first"))
    eq(select(2, unpack3(got[1])):len() > 0, true)
    local t1 = ns.JsonDecode(select(3, unpack3(got[1])))
    eq(t1.ib, 1); eq(t1.ts, ts)
    printed = {}
    eq(J.Send("second"), false)
    eq(#got, 1, "the second question is not sent")
    assert(table.concat(printed, "\n"):find("John is still thinking about your last question", 1, true), table.concat(printed, "\n"))
    -- answered at the second read: slots 1 and 2 are used, the next strip says ib = 3
    o.slots[2] = { id = "q0001", ts = now + 10, text = "ok" }
    fire(); fire()
    assert(J.Send("third"))
    local t2 = ns.JsonDecode(select(3, unpack3(got[2])))
    eq(t2.ib, 3, "next never-read slot"); eq(t2.ts, now)
    -- after a give-up (4 reads) the pointer is at 7
    for _ = 1, 4 do fire() end
    assert(J.Send("fourth"))
    eq(ns.JsonDecode(select(3, unpack3(got[3]))).ib, 7)
end)

-- schedule matrix: the toc of TorporSim_Inbox01 advertises a schedule (new TorporSync); the strip says which one the addon uses (rs)
T.test_advertised_schedule_matrix = wrap(function()
    local function ask(meta)
        local ns = setup({ meta = meta })
        local got = {}
        ns.Strip.Send = function(p) got[#got + 1] = p end
        assert(ns.John.Send("q"))
        return ns.John, ns.JsonDecode((got[1]:match("^[^|]*|[^|]*|(.*)$")))
    end
    local J, snap = ask("2,4,7,11,16,23,33,50,75")
    eq(table.concat(J.SCHEDULE, ","), "2,4,7,11,16,23,33,50,75"); eq(snap.rs, "2,4,7,11,16,23,33,50,75")
    eq(timers[1].d, 2, "first read at ts+2")
    assert(J.StatusText():find("check 1 of 9", 1, true), J.StatusText())
    for i = 1, 8 do fire() end
    eq(now - 1700000000, 50, "the eighth read ran at ts+50"); eq(timers[#timers].d, 25, "the ninth is 25 s later (ts+75)")
    eq(J.Used(), 8, "one slot per read")
    -- old TorporSync (no metadata): old schedule, no rs
    J, snap = ask(nil)
    eq(table.concat(J.SCHEDULE, ","), "3,12,30,75"); eq(snap.rs, nil); eq(timers[1].d, 3)
    assert(J.StatusText():find("check 1 of 4", 1, true), J.StatusText())
    -- invalid or throwing metadata: old schedule, no rs
    for _, bad in ipairs({ "", "5,5,6", "9,3", "0,4", "1,2,3,4,5,6,7,8,9,10,11,12,13", "1,121", "a,b", "2,4,", "boom" }) do
        J, snap = ask(bad)
        eq(table.concat(J.SCHEDULE, ","), "3,12,30,75", bad); eq(snap.rs, nil, bad)
    end
end)

T.test_idle_never_reads_an_inbox = wrap(function()
    local ns = setup({ slots = {} })
    eq(#timers, 0); eq(#loaded, 0)
    ns.John.Schedule()
    eq(#timers, 0, "no question in flight: no timer")
end)

T.test_voice_hook_off_by_default_and_guarded = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    local J = ns.John
    local spoken = {}
    _G.C_VoiceChat = { SpeakText = function(voice, text) spoken[#spoken + 1] = text end, GetTtsVoices = function() return { { voiceID = 3 } } end }
    J.Speak("Hello |cffff0000there|r")
    eq(#spoken, 0, "off by default")
    ns.Settings.Set("johnVoice", true)
    J.Speak("Hello |cffff0000there|r")
    eq(#spoken, 1); eq(spoken[1], "Hello there", "escape codes stripped")
    _G.C_VoiceChat = nil
    J.Speak("no api") -- no error
end)

T.test_voice_slot_played_once_on_dialog_channel = wrap(function()
    local o = { slots = {} }
    local ns = setup(o)
    local J = ns.John
    local played = {}
    _G.PlaySoundFile = function(path, ch) played[#played + 1] = { path, ch }; return true, 1 end -- willPlay, handle
    o.slots[1] = { id = "v1", ts = now + 1, text = "Hi", voice = "slot07" }
    o.slots[2] = { id = "v2", ts = now + 1, text = "Again", voice = "slot07" }
    o.slots[3] = { id = "v3", ts = now + 1, text = "Bad", voice = "slot99" }
    J.Send("q"); J.PollOnce()
    eq(#played, 1); eq(played[1][1], "Interface\\AddOns\\TorporSim\\Voice\\slot07.ogg"); eq(played[1][2], "Dialog")
    J.Send("q"); J.PollOnce()
    eq(#played, 1, "a played slot is never replayed this session")
    J.Send("q"); J.PollOnce()
    eq(#played, 1, "slots are slot01..slot60 only")
    -- the option turns it off; a new session may play again
    local get = ns.Settings.Get -- "johnSpeaks" is declared in Settings.lua (another agent): stub it here
    local speaks = false
    ns.Settings.Get = function(k) if k == "johnSpeaks" then return speaks end return get(k) end
    eq(J.PlayVoice("slot08"), false)
    speaks = true
    eq(J.PlayVoice("slot08"), true)
    J.NewSession()
    eq(J.PlayVoice("slot07"), true)
    -- an empty slot (the client will not play it: willPlay nil, or an error) is not "spoken": the answer falls back to text to speech
    _G.PlaySoundFile = function() return nil end
    eq(J.PlayVoice("slot09"), false, "willPlay nil")
    _G.PlaySoundFile = function() error("bad file") end
    eq(J.PlayVoice("slot10"), false, "error")
    _G.PlaySoundFile = nil
end)

local function newFrame()
    local f = { text = "", shown = false, scripts = {}, hooks = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "HookScript" then return function(s, n, fn) s.hooks[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" or k == "CreateAnimationGroup" then return function() return newFrame() end end
        if k == "GetStringHeight" then return function(s) return s.strhFn and s.strhFn(s.text) or s.strh or 40 end end
        if k == "SetSize" then return function(s, w, h) s.w, s.h = w, h end end
        if k == "SetWidth" then return function(s, w) s.w = w end end
        if k == "SetHeight" then return function(s, h) s.h = h end end
        if k == "GetWidth" then return function(s) return s.w end end
        if k == "GetHeight" then return function(s) return s.h end end
        if k == "SetPoint" then return function(s, ...) s.point = { ... } end end
        if k == "ClearAllPoints" then return function(s) s.point = nil end end
        if k == "GetPoint" then return function(s) if s.point then return unpack(s.point) end end end
        if k == "SetVerticalScroll" then return function(s, v) s.vscroll = v end end
        if k == "GetVerticalScroll" then return function(s) return s.vscroll or 0 end end
        if k == "GetVerticalScrollRange" then return function(s) return s.range or 0 end end
        if k == "SetResizeBounds" then return function(s, ...) s.bounds = { ... } end end
        if k == "SetFontObject" then return function(s, o) s.fontObj = o end end
        if k == "SetFocus" then return function(s) s.focused = true end end
        if k == "ClearFocus" then return function(s) s.focused = false end end
        return function(s) return s end
    end })
end

T.test_window_builds_with_fake_frames = wrap(function()
    local o = { slots = {},  }
    local ns = setup(o)
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.UISpecialFrames = {}
    _G.GameTooltip = nil
    _G.InCombatLockdown = function() return false end
    local J = ns.John
    J.Window()
    J.Open()
    assert(J.win and J.win:IsShown())
    o.slots[1] = { id = "w1", ts = now + 1, text = "Shown in the window" }
    J.Send("q")
    J.PollOnce()
    assert(J.win.body.text:find("Shown in the window", 1, true), J.win.body.text)
    assert(J.win.copy.text:find("Shown in the window", 1, true))
    assert(J.win.info.tip:find("01", 1, true) and J.win.info.tip:find("of 60", 1, true), J.win.info.tip)
    assert(J.win.status.text:find("Ask anything about WoW: Forever", 1, true), "plain-words subtitle")
    -- in combat the window waits
    _G.InCombatLockdown = function() return true end
    J.win:Hide()
    J.Open()
    assert(not J.win:IsShown(), "waits for combat to end")
    _G.InCombatLockdown = function() return false end
    J.OnEvent("PLAYER_REGEN_ENABLED")
    assert(J.win:IsShown())
    _G.CreateFrame, _G.UIParent, _G.UISpecialFrames = nil, nil, nil
end)

T.test_answer_pins_copy_and_clickable_coordinates = wrap(function()
    local o = { slots = {} }
    local ns = setup(o)
    local J = ns.John
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame(); _G.UISpecialFrames = {}; _G.GameTooltip = nil
    _G.InCombatLockdown = function() return false end
    local marked = {}
    ns.Marks.Set = function(points, keep) marked[#marked + 1] = { points = points, keep = keep }; return #points end
    ns.Marks.Clear = function() marked.cleared = true end
    local pins = { { zone = "Stranglethorn Vale", x = 27, y = 77.1, label = "Bloodscalp" }, { zone = "Stranglethorn Vale", x = 28.4, y = 79, label = "" }, { zone = "Bad", x = 120, y = 5 } }
    o.slots[1] = { id = "q0001", ts = now + 1, text = "Troll spawns in Stranglethorn Vale at (27, 77.1) and (28.4, 79).", copy = "/way Stranglethorn Vale 27 77.1", pins = pins }
    J.Send("where are the Bloodscalp trolls?")
    J.PollOnce()
    local a = J.Answers()[1]
    eq(a.copy, "/way Stranglethorn Vale 27 77.1"); eq(#a.pins, 2, "the pin outside 0-100 is dropped")
    eq(#marked, 1, "an answer with pins marks them at once"); eq(marked[1].keep, false); eq(marked[1].points[2].x, 28.4)
    local w = J.win
    eq(w.copy.value, "/way Stranglethorn Vale 27 77.1", "the copy box shows `copy`")
    local body = w.body.text
    assert(body:find("|Htsimmark:1:1|h27, 77.1|h", 1, true), body)
    assert(body:find("|Htsimmark:1:2|h28.4, 79|h", 1, true), body)
    -- a click on a coordinate marks that point alone; shift adds
    local click = w.child.scripts.OnHyperlinkClick
    click(w.child, "tsimmark:1:2", "28.4, 79", "LeftButton")
    eq(#marked, 2); eq(marked[2].keep, false); eq(#marked[2].points, 1); eq(marked[2].points[1].x, 28.4); eq(marked[2].points[1].zone, "Stranglethorn Vale")
    _G.IsShiftKeyDown = function() return true end
    click(w.child, "tsimmark:1:1", "27, 77.1", "LeftButton")
    eq(marked[3].keep, true)
    _G.IsShiftKeyDown = nil
    eq(J.OnLink("tsimmark:9:9"), false, "no such point"); eq(J.OnLink("item:1234"), false)
    -- an answer without pins: coordinates in the text still work, Mark all marks them all, Clear marks clears
    o.slots[2] = { id = "q0002", ts = now + 1, text = "Go to Westfall (43, 72) or (44.5, 70.2)." }
    J.Send("deadmines?")
    J.PollOnce()
    local n = #marked
    assert(w.body.text:find("|Htsimmark:2:2|h44.5, 70.2|h", 1, true), w.body.text)
    eq(w.copy.value, "/way Westfall 43.0 72.0", "no copy field: the first point as a /way line")
    J.MarkAll()
    eq(#marked, n + 1); eq(#marked[n + 1].points, 2); eq(marked[n + 1].points[1].zone, "Westfall")
    w.clearBtn.scripts.OnClick(w.clearBtn); eq(marked.cleared, true)
    -- an escape in the answer is not a link
    o.slots[3] = { id = "q0003", ts = now + 1, text = "|Hitem:1|h[Fake]|h at (1, 2) in Westfall" }
    J.Send("x"); J.PollOnce()
    assert(w.body.text:find("||Hitem:1||h[Fake]||h", 1, true), w.body.text)
    _G.CreateFrame, _G.UIParent, _G.UISpecialFrames = nil, nil, nil
end)

-- window UX: the window opens with the fake frames; every frame is kept so a test can find the resize grip
local frames
local function winSetup(o)
    local ns = setup(o)
    frames = {}
    _G.CreateFrame = function() local f = newFrame(); frames[#frames + 1] = f; return f end
    _G.UIParent = newFrame(); _G.UISpecialFrames = {}; _G.GameTooltip = nil
    _G.InCombatLockdown = function() return false end
    return ns
end
local function winDone() _G.CreateFrame, _G.UIParent, _G.UISpecialFrames, _G.TorporSimCharDB, _G.TorporSimJohnFrame = nil, nil, nil, nil, nil end
local function gripOf() for _, f in ipairs(frames) do if f.scripts.OnMouseUp then return f end end end

-- every line of text is 20 px tall
local function lineH(t) return select(2, t:gsub("\n", "\n")) * 20 + 20 end

T.test_window_follows_newest_answer_unless_scrolled_up = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    J.Open()
    local w = J.win
    w.body.strhFn = lineH
    w.scroll:SetHeight(300)
    local long = {}
    for i = 1, 40 do long[i] = "line " .. i end
    o.slots[1] = { id = "a1", ts = now + 1, text = table.concat(long, "\n") }
    J.Send("q1")
    eq(w.scroll.vscroll, 0, "a question sent scrolls to the bottom (the text is shorter than the view)")
    J.PollOnce()
    -- blocks: You q1 (2 lines), John header + 40 lines; the question is short (60 px <= a third of the view): it stays above the header
    eq(w.scroll.vscroll, 0, "answer arrived: the question block (the start of the exchange) is at the top")
    assert(not w.newBtn:IsShown(), "no New answer button when following")
    -- a second exchange: the view follows to the start of the new answer, with its question above it
    o.slots[2] = { id = "a2", ts = now + 1, text = table.concat(long, "\n") }
    J.Send("q2")
    eq(w.scroll.vscroll, w.child.h - 300, "a question sent scrolls to the bottom")
    J.PollOnce()
    eq(w.scroll.vscroll, (2 + 1 + 41 + 1) * 20, "the second question's block is at the top: after You, John, blank lines of exchange 1")
    -- the player scrolls up to read; the next answer must not pull the view away
    w.scroll.range, w.scroll.vscroll = 1500, 100
    w.scroll.hooks.OnVerticalScroll(w.scroll)
    o.slots[3] = { id = "a3", ts = now + 1, text = "third answer" }
    J.Send("q3")
    eq(w.scroll.vscroll, w.child.h - 300, "sending a question jumps to the newest")
    w.scroll.range, w.scroll.vscroll = 1500, 100
    w.scroll.hooks.OnVerticalScroll(w.scroll)
    J.PollOnce()
    eq(w.scroll.vscroll, 100, "scrolled up: the view stays")
    assert(w.newBtn:IsShown(), "New answer button offered")
    w.newBtn.scripts.OnClick(w.newBtn)
    eq(w.scroll.vscroll, w.child.h - 300, "the button jumps to the newest"); assert(not w.newBtn:IsShown())
    winDone()
end)

T.test_window_long_answer_starts_at_the_top_with_header_when_question_is_long = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    J.Open()
    local w = J.win
    w.body.strhFn = lineH
    w.scroll:SetHeight(90) -- a third of the view = 30 px: the 2-line question (40 px) does not fit above the header
    local long = {}
    for i = 1, 40 do long[i] = "line " .. i end
    o.slots[1] = { id = "a1", ts = now + 1, text = "intro" }
    o.slots[2] = { id = "a2", ts = now + 1, text = table.concat(long, "\n") }
    J.Send("q1"); J.PollOnce(); J.Send("q2"); J.PollOnce()
    -- You q1 (2) + blank + John (2) + blank + You q2 (2) + blank = 9 lines before the header of the second answer
    eq(w.scroll.vscroll, 9 * 20, "the header of the new answer is at the top")
    winDone()
end)

T.test_window_size_and_place_saved_per_character = wrap(function()
    _G.TorporSimCharDB = nil
    local ns = winSetup({})
    ns.John.Open()
    local w = ns.John.win
    eq(w.w, 520, "default width"); eq(w.h, 440, "default height")
    eq(w.bounds[1], 380); eq(w.bounds[2], 280); eq(w.bounds[3], 900); eq(w.bounds[4], 800)
    w:SetSize(700, 500); w:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", 40, 600)
    gripOf().scripts.OnMouseUp(gripOf())
    eq(_G.TorporSimCharDB.john.w, 700); eq(_G.TorporSimCharDB.john.h, 500)
    w:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", 55, 620)
    w.scripts.OnDragStop(w)
    eq(_G.TorporSimCharDB.john.x, 55)
    -- /reload: the same size and place
    local ns2 = winSetup({})
    local w2 = ns2.John.Window()
    eq(w2.w, 700); eq(w2.h, 500); eq(w2.point[1], "TOPLEFT"); eq(w2.point[3], "BOTTOMLEFT"); eq(w2.point[4], 55); eq(w2.point[5], 620)
    -- out of range values are clamped; /john reset puts it back
    _G.TorporSimCharDB.john = { w = 5000, h = 10 }
    eq(select(1, ns2.John.SavedSize()), 900); eq(select(2, ns2.John.SavedSize()), 280)
    ns2.John.Slash("reset")
    eq(w2.w, 520); eq(w2.h, 440); eq(w2.point[1], "CENTER"); eq(_G.TorporSimCharDB.john.w, nil)
    winDone()
end)

T.test_window_buttons_only_when_relevant_to_the_answer = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    ns.Guide.Decode = function() return { steps = { 1, 2 }, title = "T" } end
    J.Open()
    local w = J.win
    local function shown() return { mark = w.markBtn:IsShown(), clear = w.clearBtn:IsShown(), guide = w.guideBtn:IsShown(), copy = w.copyBtn:IsShown() } end
    local s = shown(); assert(not (s.mark or s.clear or s.guide or s.copy), "no answer: no buttons")
    o.slots[1] = { id = "b1", ts = now + 1, text = "Just talk, no places." }
    J.Send("q"); J.PollOnce()
    s = shown(); assert(not (s.mark or s.clear or s.guide or s.copy), "plain answer: no buttons")
    o.slots[2] = { id = "b2", ts = now + 1, text = "Go to Westfall (43, 72)." }
    J.Send("q"); J.PollOnce()
    s = shown(); assert(s.clear and s.copy and not s.mark and not s.guide, "one place: clear + copy")
    eq(w.copyBtn.text, "Copy /way")
    o.slots[3] = { id = "b3", ts = now + 1, text = "Westfall (43, 72) or (44.5, 70.2).", guide = "G" }
    J.Send("q"); J.PollOnce()
    s = shown(); assert(s.mark and s.clear and s.guide and s.copy, "two places and a guide: all four")
    w.copyBtn.scripts.OnClick(w.copyBtn)
    assert(w.copy:IsShown() and w.copy.focused, "Copy shows the box with the line selected")
    w.copy.scripts.OnEditFocusLost(w.copy)
    assert(not w.copy:IsShown())
    winDone()
end)

-- F300: a prepared (protected) tool call shows as one button under the answer; only the player's click runs it
T.test_window_prepared_tool_button_runs_on_click_only = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    J.Open()
    local w = J.win
    assert(not w.toolBtn:IsShown(), "no prepared action: no button")
    local before = ns.Settings.Get("tips")
    o.slots[1] = { id = "t1", ts = now + 1, text = "Want tips off?", tools = { { name = "settings.toggle", args = { key = "tips" } } } }
    J.Send("q"); J.PollOnce()
    assert(w.toolBtn:IsShown(), "the prepared action is a button")
    assert(w.toolBtn.text:find("Turn off", 1, true), tostring(w.toolBtn.text))
    eq(ns.Settings.Get("tips"), before, "John's call alone changes nothing")
    w.toolBtn.scripts.OnClick(w.toolBtn)
    eq(ns.Settings.Get("tips"), not before, "the click does it")
    assert(not w.toolBtn:IsShown(), "one click, then gone")
    winDone()
end)

T.test_slash_tools_lists_and_turns_tools_off = wrap(function()
    local ns = setup()
    local said = {}
    _G.print = function(s) said[#said + 1] = tostring(s) end
    ns.John.Slash("tools off way.set")
    eq(ns.Tools.Allowed("way.set"), false)
    eq(ns.Tools.Call("way.set", { zone = "Elwynn Forest", x = 1, y = 2 }).err, "turned off in settings")
    ns.John.Slash("tools")
    local all = table.concat(said, "\n")
    assert(all:find("way.set (off)", 1, true) and all:find("market.price", 1, true), all)
    ns.John.Slash("tools on way.set")
    eq(ns.Tools.Allowed("way.set"), true)
    ns.John.Slash("tools off nope.nope")
    assert(said[#said]:find("unknown tool", 1, true), said[#said])
end)

T.test_window_input_up_arrow_recalls_questions_and_slash_focuses = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    o.slots[1] = { id = "c1", ts = now + 1, text = "A" }
    o.slots[2] = { id = "c2", ts = now + 1, text = "B" }
    J.Send("first one"); J.PollOnce(); J.Send("second one"); J.PollOnce()
    _G.SlashCmdList.TSIMJOHN("")
    local w = J.win
    assert(w:IsShown() and w.input.focused, "/john with no text focuses the input")
    local arrow = w.input.scripts.OnArrowPressed
    arrow(w.input, "UP"); eq(w.input.text, "second one")
    arrow(w.input, "UP"); eq(w.input.text, "first one")
    arrow(w.input, "UP"); eq(w.input.text, "first one", "stays at the oldest")
    arrow(w.input, "DOWN"); eq(w.input.text, "second one")
    arrow(w.input, "DOWN"); eq(w.input.text, "", "past the newest: empty")
    w.input.scripts.OnEscapePressed(w.input); assert(not w.input.focused, "Esc leaves the input")
    winDone()
end)

T.test_window_status_while_waiting_and_font_option = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    J.Open()
    local w = J.win
    eq(ns.Settings.Get("johnFont"), "normal", "normal text size by default")
    J.ApplyFont(); eq(w.body.fontObj, "TorporBodyBig")
    o.slots[1] = { id = "d1", ts = now + 1, text = "Answer" }
    J.Send("q")
    assert(w.wait.text:find("John is thinking... (answer in ~3 s, check 1 of 4)", 1, true), w.wait.text)
    J.PollOnce()
    eq(w.wait.text, "", "the status goes when the answer comes")
    ns.Settings.Set("johnFont", "large"); J.ApplyFont(); eq(w.body.fontObj, "TorporBodyLarge")
    J.Slash("font small"); eq(w.body.fontObj, "TorporBody"); eq(ns.Settings.Get("johnFont"), "small")
    eq(ns.Settings.Set("johnFont", "huge"), "normal", "an unknown size falls back")
    winDone()
end)

-- 4.20: /john quest <id|name> is answered in game from the quest graph (no strip, no inbox slot)
T.test_john_quest_answers_locally_without_an_inbox_slot = wrap(function()
    local ns = setup()
    local J = ns.John
    local asked
    ns.QuestGraph = { Answer = function(q, lvl) asked = { q, lvl }; return { text = "The Finale (quest 4)", pins = { { zone = "Elwynn Forest", x = 40, y = 50 } } } end }
    local before = #J.Answers()
    _G.SlashCmdList.TSIMJOHN("quest The Finale")
    eq(asked[1], "the finale", "query"); eq(asked[2], 60, "level")
    local a = J.Answers()[#J.Answers()]
    eq(#J.Answers(), before + 1); eq(a.text, "The Finale (quest 4)"); eq(a.q, "quest The Finale"); eq(a.pins[1].zone, "Elwynn Forest")
    eq(#loaded, 0, "no inbox read"); eq(J.PendingCount(), 0, "nothing in flight")
end)

-- F074: /john target and /john item are answered locally by CheatSheet.lua (no strip, no inbox slot)
T.test_john_target_and_item_answer_locally = wrap(function()
    local ns = setup()
    local J = ns.John
    ns.CheatSheet = { Target = function() return { text = "Defias Thug: no mechanics yet (not verified)." } end,
        Item = function(a) return { text = "item arg [" .. a .. "]" } end }
    _G.SlashCmdList.TSIMJOHN("target")
    local a = J.Answers()[#J.Answers()]
    eq(a.text, "Defias Thug: no mechanics yet (not verified)."); eq(a.q, "target"); eq(a.isLocal, true)
    _G.SlashCmdList.TSIMJOHN("item 2589")
    eq(J.Answers()[#J.Answers()].text, "item arg [2589]")
    eq(#loaded, 0, "no inbox read"); eq(J.PendingCount(), 0, "nothing in flight")
end)

-- F073: [Flag / Fix] on every answer: ids only (answer id, map, npc, item and quest ids), never names or the question's text
T.test_flag_fix_sends_ids_only = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    _G.UnitGUID = function(u) if u == "target" then return "Creature-0-1-0-12-448-0000ABCDEF" end return "Player-1-00000001" end
    local added = {}
    ns.Feedback = { Add = function(s) added[#added + 1] = s; return { id = "fb1", s = s } end }
    J.Open()
    local w = J.win
    o.slots[1] = { id = "f1", ts = now + 1, text = "Hogger is at (30, 60) in Elwynn Forest." }
    J.Send("is |cff1eff00|Hitem:2589::::|h[Linen Cloth]|h|r for |Hquest:96125:60|h[The Hunt]|h|r near Defias Thug?")
    J.PollOnce()
    local a = J.Answers()[1]
    eq(a.ids.m, 1433, "map"); eq(a.ids.npc, 448, "npc"); eq(a.ids.i[1], 2589, "item"); eq(a.ids.q[1], 96125, "quest")
    assert(w.body.text:find("|Htsimflag:1|h[Flag / Fix]|h", 1, true), w.body.text)
    w.child.scripts.OnHyperlinkClick(w.child, "tsimflag:1", "[Flag / Fix]", "LeftButton") -- no popup in the test client: flags at once
    eq(#added, 1)
    local s = added[1]
    eq(s, "Flag/Fix a=f1 m=1433 npc=448 i=2589 q=96125")
    for _, bad in ipairs({ "Torpor", "Defias", "Linen", "Hunt", "Hogger" }) do assert(not s:find(bad, 1, true), bad .. " leaked: " .. s) end
    assert(w.body.text:find("[Flagged]", 1, true) and not w.body.text:find("tsimflag:1", 1, true), "flagged once, then a plain mark")
    eq(J.Flag(1, "x"), false, "a flagged answer is not flagged twice")
    -- a player's target and a fix note: players are never ids; the note rides after the ids, cut to the feedback limit
    _G.UnitGUID = function(u) return "Player-1-00000002" end
    o.slots[2] = { id = "f2", ts = now + 1, text = "B" }
    J.Send("plain question"); J.PollOnce()
    eq(J.Answers()[2].ids.npc, nil, "a player target is no id")
    assert(J.Flag(2, "  He moved to (31, 61).  "))
    eq(added[2], "Flag/Fix a=f2 m=1433: He moved to (31, 61).")
    assert(J.Flag(2, nil) == false)
    _G.UnitGUID = nil
    winDone()
end)

-- F073: every prepared action (up to Tools.PREPARED_MAX) is its own button under the answer; each click runs only its own
T.test_window_shows_every_prepared_action = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J = ns.John
    J.Open()
    local w = J.win
    local tips, voice = ns.Settings.Get("tips"), ns.Settings.Get("johnSpeaks")
    o.slots[1] = { id = "t2", ts = now + 1, text = "Two switches.", tools = { { name = "settings.toggle", args = { key = "tips" } }, { name = "settings.toggle", args = { key = "johnSpeaks" } } } }
    J.Send("q"); J.PollOnce()
    assert(w.toolBtns[1]:IsShown() and w.toolBtns[2]:IsShown() and not w.toolBtns[3]:IsShown(), "two prepared: two buttons")
    w.toolBtns[2].scripts.OnClick(w.toolBtns[2])
    eq(ns.Settings.Get("johnSpeaks"), not voice, "the second button runs the second action")
    eq(ns.Settings.Get("tips"), tips, "and only that one")
    assert(w.toolBtns[1]:IsShown() and not w.toolBtns[2]:IsShown(), "one left")
    winDone()
end)

-- F073 John tools: john.flag prepares the [Flag / Fix] button for the newest answer; john.flags counts what waits to go out
T.test_john_flag_tools = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J, TL = ns.John, ns.Tools
    local added = {}
    ns.Feedback = { Add = function(s) added[#added + 1] = s; return { id = "fb1", s = s } end, Unrelayed = function() return { 1, 2 } end }
    eq(TL.reg["john.flag"].kind, "prepare"); eq(TL.reg["john.flags"].kind, "read")
    eq(TL.Call("john.flag", {}).err, "no answer to flag")
    o.slots[1] = { id = "g1", ts = now + 1, text = "A", tools = { { name = "john.flag" } } }
    J.Send("q"); J.PollOnce()
    eq(#added, 0, "John's call alone sends nothing")
    eq(TL.Click(#TL.Prepared()), true)
    eq(#added, 1); assert(added[1]:find("^Flag/Fix a=g1"), added[1])
    eq(TL.Call("john.flags", {}).r.queued, 2)
    winDone()
end)

-- F073 review: a prepared [Flag / Fix] flags the answer it was made for, even after older answers are trimmed (30 kept)
T.test_john_flag_button_follows_its_answer_after_a_trim = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J, TL = ns.John, ns.Tools
    local added = {}
    ns.Feedback = { Add = function(s) added[#added + 1] = s; return { id = "fb1", s = s } end }
    o.slots[1] = { id = "h0", ts = now + 1, text = "A" }
    J.Send("q0"); J.PollOnce()
    o.slots[2] = { id = "h1", ts = now + 1, text = "B", tools = { { name = "john.flag" } } }
    J.Send("q1"); J.PollOnce()
    o.slots[3] = { id = "h2", ts = now + 1, text = "C" }
    J.Send("q2"); J.PollOnce()
    eq(#J.Answers(), 3, "three answers"); eq(#TL.Prepared(), 1, "one prepared")
    table.remove(J.Answers(), 1) -- what the 31st answer does to the oldest
    eq(TL.Click(#TL.Prepared()), true)
    eq(#added, 1); assert(added[1]:find("^Flag/Fix a=h1"), added[1])
    winDone()
end)

-- F133 source-confidence pills: an answer may say where it comes from (conf = verified | guild | ai); the window shows an ASCII pill
-- in its name line, an unknown or missing value shows none, and john.sources tells John (and counts) the answers by source
T.test_source_confidence_pills = wrap(function()
    local o = { slots = {} }
    local ns = winSetup(o)
    local J, TL, TH = ns.John, ns.Tools, ns.Theme
    eq(TH.Confidence("verified"), "|cff4CC26A[Verified 1.60.1]|r"); eq(TH.Confidence("guild"), "|cffF0B938[Guild Measured]|r"); eq(TH.Confidence("ai"), "|cff9AA0AD[AI Free-Form]|r")
    eq(TH.Confidence("|cffff0000x|r"), "", "an unknown value is never echoed"); eq(TH.Confidence(nil), "")
    for _, k in ipairs({ "verified", "guild", "ai" }) do assert(not TH.Confidence(k):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):find("[\128-\255]"), "ASCII only") end
    J.Open()
    o.slots[1] = { id = "c1", ts = now + 1, text = "A", conf = "verified" }
    o.slots[2] = { id = "c2", ts = now + 1, text = "B", conf = "guild" }
    o.slots[3] = { id = "c3", ts = now + 1, text = "C", conf = "<script>" }
    o.slots[4] = { id = "c4", ts = now + 1, text = "D", conf = "ai" }
    for i = 1, 4 do J.Send("q" .. i); J.PollOnce() end
    local a = J.Answers()
    eq(a[1].conf, "verified"); eq(a[2].conf, "guild"); eq(a[3].conf, nil, "unknown value dropped"); eq(a[4].conf, "ai")
    local t = J.win.body.text
    assert(t:find("[Verified 1.60.1]", 1, true) and t:find("[Guild Measured]", 1, true) and t:find("[AI Free-Form]", 1, true), t)
    assert(not t:find("script", 1, true))
    eq(TL.reg["john.sources"].kind, "read")
    local r = TL.Call("john.sources", {}).r
    eq(r.verified, 1); eq(r.guild, 1); eq(r.ai, 1); eq(r.unstated, 1); eq(r.newest, "ai")
    winDone()
end)

return T
