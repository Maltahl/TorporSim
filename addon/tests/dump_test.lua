-- Dump.lua: /tsim dump throttling (calls per frame), combat pause, part selection, per-part errors, merchant, club privacy, export excludes dump.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local said, n

local function setup(...)
    Mock.reset()
    said, n = {}, 0
    _G.CreateFrame, _G.TorporSimDB, _G.InCombatLockdown = nil, {}, function() return false end
    _G.print = function(m) said[#said + 1] = tostring(m) end
    _G.C_Map = { GetMapInfo = function(id) n = n + 1; if id % 3 == 0 then return { name = "Map" .. id, mapType = 5, parentMapID = 1 } end end }
    local ns = Mock.load("Dump", ...)
    return ns, ns.Dump
end
-- WoW cannot yield across pcall (or any C boundary): while the dump runs, a yield inside pcall errors as in the client
local realPcall, realYield = pcall, coroutine.yield
local function wowRules(on)
    if not on then _G.pcall, coroutine.yield = realPcall, realYield; return end
    local depth = 0
    _G.pcall = function(f, ...)
        depth = depth + 1
        local r = { n = 0 }
        local function keep(...) r.n = select("#", ...); for i = 1, r.n do r[i] = (select(i, ...)) end end
        keep(realPcall(f, ...))
        depth = depth - 1
        return unpack(r, 1, r.n)
    end
    coroutine.yield = function(...)
        if depth > 0 then error("attempt to yield across metamethod/C-call boundary") end
        return realYield(...)
    end
end
local function finish(D)
    wowRules(true)
    local k = 0
    while D.Running() and k < 10000 do D.Tick(); k = k + 1 end
    wowRules(false)
    return k
end
local function saidHas(s) for _, l in ipairs(said) do if l:find(s, 1, true) then return true end end return false end

function T.test_throttle_calls_per_tick()
    local _, D = setup()
    D.Start({ "maps" })
    D.Tick()
    assert(D.lastTickCalls >= D.BUDGET and D.lastTickCalls <= D.BUDGET + 5 and n > 50 and n < D.BUDGET, "first frame: " .. D.lastTickCalls .. " calls, " .. n .. " maps")
    local ticks = finish(D)
    assert(n == D.MAXID.maps, n)
    assert(ticks >= D.MAXID.maps / D.BUDGET - 1, "ticks " .. ticks)
    local m = _G.TorporSimDB.dump.parts.maps
    assert(m.done and m.n == 1000 and m.list[3].n == "Map3", tostring(m.n))
    assert(saidHas("50% (maps)") and saidHas("done") and saidHas("/reload to save"))
end

function T.test_no_yield_inside_pcall_as_in_wow()
    local _, D = setup()
    _G.C_QuestLog = { GetAllCompletedQuestIDs = function() return { 7, 3 } end, IsQuestFlaggedCompleted = function(id) return id == 3 end }
    D.Start({ "maps", "quests" }); finish(D)
    local p = _G.TorporSimDB.dump.parts
    for _, name in ipairs({ "maps", "quests" }) do
        local e = p[name].err or {}
        assert(not e["(part)"] and not e["(step)"], name .. ": " .. tostring((e["(part)"] or e["(step)"] or {}).msg))
    end
    assert(p.maps.n == 1000, tostring(p.maps.n))
    assert(p.quests.completed[1] == 3 and p.quests.completed[2] == 7, "completed ids come from GetAllCompletedQuestIDs, sorted")
end

function T.test_combat_pauses_and_refuses_start()
    local _, D = setup()
    _G.InCombatLockdown = function() return true end
    assert(not D.Start({ "maps" }) and not D.Running() and saidHas("not in combat"))
    _G.InCombatLockdown = function() return false end
    D.Start({ "maps" }); D.Tick()
    local before = n
    D.OnEvent("PLAYER_REGEN_DISABLED")
    for _ = 1, 5 do D.Tick() end
    assert(n == before and D.Paused() and saidHas("paused"))
    D.OnEvent("PLAYER_REGEN_ENABLED"); D.Tick()
    assert(n > before and saidHas("resumed"))
    _G.InCombatLockdown = function() return true end -- lockdown alone also holds it
    local mid = n; D.Tick(); assert(n == mid)
end

function T.test_part_selection_and_unknown()
    local _, D = setup()
    _G.GetFactionInfoByID = function(id) if id == 729 then return "Frostwolf Clan", "", 5 end end
    D.Command("factions"); finish(D)
    local p = _G.TorporSimDB.dump.parts
    assert(p.factions and p.factions.byId[729][1] == "Frostwolf Clan" and p.maps == nil)
    said = {}; D.Command("bogus")
    assert(saidHas("parts: all") and not D.Running())
    D.Command("clear"); assert(_G.TorporSimDB.dump == nil)
end

function T.test_errors_and_missing_recorded()
    local _, D = setup()
    _G.GetFactionInfoByID = function(id) if id == 5 or id == 6 then error("boom " .. id) end end
    _G.GetNumFactions = nil
    D.Start({ "factions", "pvp" }); finish(D)
    local f = _G.TorporSimDB.dump.parts.factions
    assert(f.err.GetFactionInfoByID.n == 2 and f.err.GetFactionInfoByID.msg:find("boom 5"), tostring(f.err.GetFactionInfoByID.n))
    assert(f.missing.GetNumFactions)
    assert(_G.TorporSimDB.dump.parts.pvp.done)
    assert(saidHas("with errors"))
end

function T.test_api_names_only_and_items_from_plan()
    local _, D = setup()
    _G.C_PvP = { GetHonor = function() return 5 end, JoinBattlefield = function() error("an action was called") end }
    _G.TorporSimDB.plan = { top = { [1] = { { 19019, 50 }, { 19019, 40, 60 } } }, set = { [2] = 12345 } }
    _G.TorporSimDB.bank = { ["Me-"] = { items = { { id = 1729, loc = "bank" } } } }
    _G.GetItemInfo = function(id) return "Item" .. id, nil, 4, 60, 55, "Weapon", "Sword", 1, "INVTYPE_WEAPON", 1, 12345, 2, 7, 1 end
    D.Start({ "api", "pvp", "items" }); finish(D)
    local p = _G.TorporSimDB.dump.parts
    local found = false
    for _, k in ipairs(p.api.ns.C_Map) do if k == "GetMapInfo" then found = true end end
    assert(found and p.api.want.C_PvP == true and p.api.want.C_Club == false)
    assert(p.pvp.cpvp.GetHonor[1] == 5 and p.pvp.cpvp.JoinBattlefield == nil and not p.pvp.err)
    assert(p.items.info[19019][11] == 12345 and p.items.info[12345][1] == "Item12345" and p.items.info[1729] and p.items.n == 3, tostring(p.items.n))
end

function T.test_merchant_only_when_on()
    local _, D = setup()
    _G.UnitName = function() return "Vendor Bob" end
    _G.UnitGUID = function() return "Creature-0-1-2-3-4567-0000" end
    _G.GetMerchantNumItems = function() return 2 end
    _G.GetMerchantItemInfo = function(i) return "Thing" .. i, 1, 100 * i, 1, -1, true, true, i == 2 end
    _G.GetMerchantItemLink = function(i) return "|Hitem:" .. (900 + i) .. ":0|h" end
    _G.GetMerchantItemCostInfo = function(i) return i == 2 and 1 or 0 end
    _G.GetMerchantItemCostItem = function() return 1, 30, nil, "Honor" end
    D.OnEvent("MERCHANT_SHOW")
    assert(_G.TorporSimDB.dump == nil or next(_G.TorporSimDB.dump.merchants) == nil)
    D.Command("merchants on")
    D.OnEvent("MERCHANT_SHOW")
    local m = _G.TorporSimDB.dump.merchants["Vendor Bob"]
    assert(m.npcId == 4567 and #m.items == 2 and m.items[2].id == 902 and m.items[2].cost[1][2] == 30 and m.items[1].info[3] == 100)
end

function T.test_club_keeps_no_text()
    local _, D = setup()
    _G.C_Club = {
        GetGuildClubId = function() return 7 end,
        GetSubscribedClubs = function() return { {}, {} } end,
        GetClubInfo = function() return { clubId = 7, name = "Guild", description = "secret motd", broadcast = "x", memberCount = 3 } end,
        GetClubMembers = function() return { 1, 2, 3 } end,
        GetStreams = function() return { { streamId = 1, name = "Guild", subject = "officer talk" } } end,
        GetMessageRanges = function() return { { oldestMessageId = 1, newestMessageId = 2 } } end,
        GetMessagesBefore = function() return { { content = "hello there private words", author = { name = "Bob" } } } end,
    }
    D.Start({ "club" }); finish(D)
    local c = _G.TorporSimDB.dump.parts.club
    assert(c.readable == true and c.members == 3 and c.info.name == "Guild" and c.info.description == nil and c.streams[1].subject == nil)
    local blob = (Mock.load("Json")).Json.encode(c)
    assert(not blob:find("private words") and not blob:find("Bob") and not blob:find("motd"), blob)
end

function T.test_all_parts_finish_without_part_errors()
    local _, D = setup()
    _G.GetTime = function() return os.clock() * 1000 end -- items' load wait passes at once
    D.Command("all"); finish(D)
    for _, name in ipairs(D.PARTS) do
        local p = _G.TorporSimDB.dump.parts[name]
        assert(p and p.done and not (p.err and p.err["(step)"]), name .. ": " .. tostring(p and p.err and p.err["(step)"] and p.err["(step)"].msg))
    end
end

function T.test_export_excludes_dump()
    Mock.reset()
    _G.CreateFrame = nil
    _G.TorporSimDB = { dump = { parts = { api = { globals = { "DUMPMARK" } } }, merchants = { DUMPVENDOR = {} } } }
    local ns = Mock.load("Json", "Export", "Dump")
    local out = ns.BuildExport({})
    assert(type(out) == "string" and #out > 10 and not out:find("DUMP"), "dump leaked into the export")
end

-- F301 voice probe: a fake guild voice service. joinWorks=false: the join needs a click (nothing happens from the OnUpdate step)
local function voiceSetup(joinWorks)
    local ns, D = setup()
    local t = 0
    _G.GetTime = function() t = t + 0.05; return t end
    local V = { logged = false, joined = false, vol = { ["Player-1-2"] = 80 }, mode = 1, calls = {} }
    _G.Enum = { CommunicationMode = { PushToTalk = 0, OpenMic = 1 } }
    _G.PlayerLocation = { CreateFromGUID = function(_, g) return { guid = g } end }
    _G.C_Club = { GetGuildClubId = function() return 7 end,
        GetStreams = function() return { { streamId = 1, name = "Guild", streamType = 1 }, { streamId = 9, name = "Torpor Voice", streamType = 0 } } end }
    _G.C_VoiceChat = {
        IsEnabled = function() return true end, IsParentalDisabled = function() return false end,
        IsLoggedIn = function() return V.logged end, Login = function() V.logged = true; return 0 end,
        GetActiveVoiceProviderID = function() return 2 end,
        GetChannelForCommunityStream = function(c, s) if V.joined and c == 7 and s == 9 then return { channelID = 3, isActive = true } end end,
        RequestJoinAndActivateCommunityStreamChannel = function(c, s) V.calls[#V.calls + 1] = s; if joinWorks then V.joined = true end end,
        GetActiveChannelID = function() return V.joined and 3 or nil end,
        GetChannel = function(id) if id == 3 then return { channelID = 3, members = { { memberID = 1 }, { memberID = 2 } } } end end,
        GetLocalPlayerMemberID = function() return 1 end,
        GetMemberGUID = function(m) return m == 2 and "Player-1-2" or "Player-1-1" end,
        GetMemberVolume = function(loc) return V.vol[loc.guid] end,
        SetMemberVolume = function(loc, v) V.vol[loc.guid] = v end,
        GetCommunicationMode = function() return V.mode end, SetCommunicationMode = function(m) V.mode = m end,
    }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return V.lock or false end }
    _G.UnitPosition = function(u) if u == "player" then return 100.4, 200.6, 0, 0 end end
    _G.IsInInstance = function() return false, "none" end
    return ns, D, V
end

function T.test_voice_probe_not_in_all()
    local _, D = setup()
    for _, p in ipairs(D.PARTS) do assert(p ~= "voice", "voice changes volumes: never part of /tsim dump all") end
end

function T.test_voice_probe_join_volume_and_mode_round_trip_restored()
    local _, D, V = voiceSetup(true)
    D.Command("voice"); finish(D)
    local o = _G.TorporSimDB.dump.parts.voice
    assert(o.done and o.enabled == true and o.loggedIn == true and o.login.status == 0, "login")
    assert(o.stream.name == "Torpor Voice" and V.calls[1] == 9, "picks the Torpor Voice stream")
    assert(o.joinNoClick.joined == true, "joined without a click")
    assert(o.volume.before == 80 and o.volume.readBack == o.volume.set and o.volume.set ~= 80 and V.vol["Player-1-2"] == 80 and o.volume.self == false, "volume round trip, restored")
    assert(o.mode.before == 1 and o.mode.readBack == 0 and V.mode == 1, "push-to-talk read back, restored")
    assert(o.pos.ok == true and o.pos.y == 100 and o.pos.x == 201 and o.pos.inInstance == false, "UnitPosition sample")
    assert(o.lockdown == false and o.pass == true)
    assert(saidHas("PASS"), table.concat(said, "\n"))
    local blob = (Mock.load("Json")).Json.encode(_G.TorporSimDB.dump)
    assert(not blob:find("Player%-1"), "no member GUIDs kept")
end

function T.test_voice_probe_join_needs_click()
    local _, D, V = voiceSetup(false)
    D.Command("voice"); finish(D)
    local o = _G.TorporSimDB.dump.parts.voice
    assert(o.joinNoClick.called == true and o.joinNoClick.joined == false, "no-click join times out")
    assert(o.volume == nil or o.volume.skipped, "no channel, no volume test")
    assert(o.pass == false and saidHas("/tsim dump voice join"), table.concat(said, "\n"))
    said = {}
    D.Command("voice join") -- typed: runs inside the Enter keypress (a hardware event)
    assert(#V.calls == 2 and o.joinClick.called == true)
    D.OnEvent("VOICE_CHAT_CHANNEL_JOINED", 0, 3, 0, 7, 9)
    assert(saidHas("joined"), table.concat(said, "\n"))
end

function T.test_voice_log_records_lockdown_timing()
    local _, D, V = voiceSetup(true)
    D.OnEvent("PLAYER_REGEN_DISABLED")
    assert(_G.TorporSimDB.dump == nil or _G.TorporSimDB.dump.voiceLog == nil, "log only after /tsim dump voice")
    D.Command("voice"); finish(D)
    V.lock = true
    D.OnEvent("PLAYER_REGEN_DISABLED"); D.OnEvent("ADDON_RESTRICTION_STATE_CHANGED", 5, 1); D.OnEvent("ENCOUNTER_START", 1, "Boss")
    local log = _G.TorporSimDB.dump.voiceLog
    local e = log[#log]
    assert(e.ev == "ENCOUNTER_START" and e.lock == true and e.t and log[#log - 1].args[1] == 5, "events logged with lockdown state")
    D.Command("voice pos")
    assert(#_G.TorporSimDB.dump.voicePos >= 2 and _G.TorporSimDB.dump.voicePos[2].ok == true)
    local n0 = #log
    D.Command("voice off"); D.OnEvent("PLAYER_REGEN_DISABLED")
    assert(#_G.TorporSimDB.dump.voiceLog == n0, "off stops the log")
end

function T.test_voice_probe_never_changes_what_it_cannot_read_back()
    local _, D, V = voiceSetup(true)
    local sets = 0
    _G.C_VoiceChat.GetMemberVolume = function() return nil end -- unreadable (or secret): no baseline to restore
    _G.C_VoiceChat.SetMemberVolume = function() sets = sets + 1 end
    _G.C_VoiceChat.GetCommunicationMode = function() return nil end
    _G.C_VoiceChat.SetCommunicationMode = function(m) V.mode = m end
    D.Command("voice"); finish(D)
    local o = _G.TorporSimDB.dump.parts.voice
    assert(sets == 0 and o.volume.skipped, "member volume left alone without a baseline")
    assert(V.mode == 1 and o.mode.ptt == false, "talk mode left alone without a baseline")
    assert(o.pass == false)
end

return T
