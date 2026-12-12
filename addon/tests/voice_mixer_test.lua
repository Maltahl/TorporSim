-- Voice.lua mixer part (F303): distance volumes (near 8 / far 35 yd, cosine fade, floor 0, 3% deadband), pin / mute, group and instance rules,
-- layer / map / unknown muting, baseline volumes saved and restored (disable, leaving the stream, logout, crash), the guild stream join,
-- push-to-talk once, never records. Spec: torpor-specs/specs/proximity-voice.md (F303). The voice API, the roster and the clock are fakes.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function guid(n) return string.format("Player-4395-%08X", n) end
local function row(name, g) return { name, "R", 2, 60, "Shaman", "Elwynn Forest", "", "", true, 0, "SHAMAN", 0, 0, false, false, 0, g } end

-- the fake voice client: channel 9 = the "Torpor Voice" stream, members 1 (me) .. n, every member's volume starts at BASE
local BASE = 70
local function voiceEnv(n, joined)
    local E = { vol = {}, sets = 0, joined = joined ~= false, requested = 0, activated = 0, mode = 1, modeSets = 0, spoken = 0, readable = true }
    E.members = {}
    for i = 1, n do E.members[i] = { memberID = i, guid = guid(i), name = (i == 1 and "Me" or ("P" .. i)) .. "-Realm" }; E.vol[guid(i)] = BASE end
    _G.Enum = _G.Enum or {}
    _G.Enum.CommunicationMode = { PushToTalk = 0, OpenMic = 1 }
    _G.PlayerLocation = { CreateFromGUID = function(_, g) return { guid = g } end }
    _G.C_Club = {
        GetGuildClubId = function() return 77 end,
        GetStreams = function() return E.noStream and {} or { { streamId = 5, name = "General", streamType = 0 }, { streamId = 6, name = "Torpor Voice", streamType = 1 } } end,
    }
    _G.C_VoiceChat = {
        IsLoggedIn = function() return true end,
        GetActiveChannelID = function() return E.joined and 9 or nil end,
        GetChannelForCommunityStream = function() if E.joined then return { channelID = 9, isActive = true } end end,
        GetChannel = function(id) if id == 9 then return { channelID = 9, members = E.members } end end,
        GetLocalPlayerMemberID = function() return 1 end,
        GetMemberGUID = function(mid) return E.members[mid] and E.members[mid].guid end,
        GetMemberName = function(mid) return E.members[mid] and E.members[mid].name end,
        GetMemberVolume = function(loc) if E.readable then return E.vol[loc.guid] end end,
        SetMemberVolume = function(loc, v) E.vol[loc.guid] = v; E.sets = E.sets + 1 end,
        RequestJoinAndActivateCommunityStreamChannel = function() E.requested = E.requested + 1 end,
        ActivateChannel = function() E.activated = E.activated + 1 end,
        GetCommunicationMode = function() return E.mode end,
        SetCommunicationMode = function(m) E.mode = m; E.modeSets = E.modeSets + 1 end,
        SpeakText = function() E.spoken = E.spoken + 1 end,
    }
    return E
end

local function setup(opts)
    opts = opts or {}
    local ns = F.setup()
    F.units, F.timers, F.pos, F.lock = { player = { guid = guid(1), player = true } }, {}, { player = { 100, 200, 0, 1 } }, false
    _G.issecretvalue = function(v) return rawequal(v, F.Mock.SECRET) end
    _G.UnitPosition = function(u) local p = F.pos[u]; if p then return p[1], p[2], p[3], p[4] end end
    _G.UnitGUID = function(u) return (F.units[u] or {}).guid end
    _G.UnitExists = function(u) return F.units[u] ~= nil end
    _G.UnitIsPlayer = function(u) return (F.units[u] or {}).player == true end
    _G.UnitPlayerControlled = function() return false end
    _G.C_Map = { GetBestMapForUnit = function() return 1429 end }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return F.lock end }
    _G.C_Timer = { After = function(s, fn) F.timers[#F.timers + 1] = { at = F.clock + s, fn = fn } end }
    F.roster = { row("Me-Realm", guid(1)) }
    for i = 2, (opts.n or 6) do F.roster[#F.roster + 1] = row("P" .. i .. "-Realm", guid(i)) end
    _G.GetNumGuildMembers = function() return #F.roster end
    _G.GetGuildRosterInfo = function(i) local r = F.roster[i]; if r then return unpack(r) end end
    ns.Comm.RefreshRoster()
    ns.Comm.rawTo = function() return true end
    local E = voiceEnv(opts.n or 6, opts.joined)
    if opts.consent ~= false then ns.Consent.Set("voice", true); ns.Consent.Set("net", true) end
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Layer.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Voice.lua"))("TorporSim", ns)
    return ns, ns.Voice, E
end
local function beacon(ns, n, x, y, extra)
    extra = extra or {}
    local b = string.format("1;%.1f;%.1f;%d;%s;%s;0.0;0.0;g", x, y, extra.inst or 1, guid(n), extra.tags or "-")
    ns.Comm.OnAddonMsg("TorporSim", "1|V|abcd1234|1|1|" .. b, "GUILD", "P" .. n .. "-Realm")
end
local function mix(V) F.clock = F.clock + 0.25; return V.MixTick(F.clock) end

function T.test_cosine_fade_curve()
    local ns, V = setup()
    eq(V.Volume(0), 100); eq(V.Volume(8), 100); eq(V.Volume(35), 0); eq(V.Volume(80), 0)
    eq(V.Volume(21.5), 50, "halfway is half")
    local prev = 100
    for d = 9, 34, 1 do local v = V.Volume(d); assert(v <= prev and v >= 0, "monotone at " .. d); prev = v end
    eq(V.Volume(21.5, 8, 35, 20), 60, "a floor lifts the far end")
    eq(V.Volume(40, 8, 35, 20), 20)
end

function T.test_volumes_by_distance_and_unknown_muted()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); beacon(ns, 3, 121.5, 200); beacon(ns, 4, 200, 200) -- 5 yd, 21.5 yd, 100 yd; P5 never beaconed
    mix(V)
    eq(E.vol[guid(2)], 100, "near: full"); eq(E.vol[guid(3)], 50, "mid: cosine"); eq(E.vol[guid(4)], 0, "far: floor")
    eq(E.vol[guid(5)], 0, "unknown peers are muted by default")
    eq(E.vol[guid(1)], BASE, "my own volume is never touched")
end

function T.test_unknown_full_option_and_floor_option()
    local ns, V, E = setup()
    V.SetOpt("unknown", "full")
    mix(V)
    eq(E.vol[guid(5)], 100, "unknown = full")
    V.SetOpt("floor", 10); beacon(ns, 4, 200, 200); mix(V)
    eq(E.vol[guid(4)], 10, "floor option")
end

function T.test_deadband_skips_small_changes()
    local ns, V, E = setup()
    beacon(ns, 3, 121.5, 200); mix(V)
    local sets = E.sets
    beacon(ns, 3, 121.7, 200); mix(V) -- 0.2 yd: well under 3 points
    eq(E.sets, sets, "no call for a tiny change")
    beacon(ns, 3, 130, 200); mix(V)
    assert(E.sets > sets and E.vol[guid(3)] < 50, "a real change goes through")
end

function T.test_pin_and_mute()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); beacon(ns, 4, 200, 200)
    V.Mute("P2-Realm", true); V.Pin("p4", true)
    mix(V)
    eq(E.vol[guid(2)], 0, "mute: always 0"); eq(E.vol[guid(4)], 100, "pin: always full")
    V.Mute("P2-Realm", false); V.Pin("P4-Realm", false); mix(V)
    eq(E.vol[guid(2)], 100); eq(E.vol[guid(4)], 0)
    V.Pin("P3-Realm", true); V.Mute("P3-Realm", true) -- one wins, never both: the last one set
    eq(V.IsPinned("P3-Realm"), false); eq(V.IsMuted("P3-Realm"), true)
end

function T.test_other_map_and_other_layer_muted_unknown_layer_audible()
    local ns, V, E = setup()
    ns.Layer.Fresh = function() return 111, 1429 end
    beacon(ns, 2, 105, 200, { inst = 530 })               -- another map instance
    beacon(ns, 3, 105, 200, { tags = "1429:222" })        -- same zone, another layer key
    beacon(ns, 4, 105, 200, { tags = "1429:111" })        -- same layer
    beacon(ns, 5, 105, 200)                               -- no layer info: unknown stays audible
    mix(V)
    eq(E.vol[guid(2)], 0, "other map"); eq(E.vol[guid(3)], 0, "other layer"); eq(E.vol[guid(4)], 100); eq(E.vol[guid(5)], 100)
    V.SetOpt("layers", false); mix(V)
    eq(E.vol[guid(3)], 100, "layer check off")
end

function T.test_instance_group_full_others_muted()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); beacon(ns, 3, 105, 200)
    F.units.party1 = { guid = guid(2), player = true }
    _G.IsInGroup = function() return true end; _G.IsInRaid = function() return false end; _G.GetNumGroupMembers = function() return 2 end
    _G.UnitFullName = function(u) if u == "party1" then return "P2", "Realm" end; return "Me", "Realm" end
    F.instance = true
    mix(V)
    eq(E.vol[guid(2)], 100, "group member full in the instance"); eq(E.vol[guid(3)], 0, "other guildmates muted")
    V.Mute("P2-Realm", true); mix(V); eq(E.vol[guid(2)], 0, "mute still wins")
end

function T.test_no_position_holds_volumes()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    local sets = E.sets
    F.pos.player = nil -- loading screen / boat: I cannot tell where I am
    mix(V)
    eq(E.sets, sets, "nothing changes while my position is unknown"); eq(E.vol[guid(2)], 100)
end

function T.test_baseline_saved_before_first_change_and_restored_on_disable()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    eq(_G.TorporSimDB.voice.base[guid(2)], BASE, "baseline saved in SavedVariables")
    assert(E.vol[guid(2)] ~= BASE or E.vol[guid(4)] ~= BASE)
    ns.Consent.Set("voice", false); mix(V)
    for i = 2, 6 do eq(E.vol[guid(i)], BASE, "restored " .. i) end
    eq(next(_G.TorporSimDB.voice.base), nil, "baselines cleared once restored")
end

function T.test_restore_on_leaving_the_stream()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    E.joined = false; mix(V)
    for i = 2, 6 do eq(E.vol[guid(i)], BASE) end
end

function T.test_restore_on_logout_and_after_a_crash()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    V.OnLogout()
    for i = 2, 6 do eq(E.vol[guid(i)], BASE, "logout " .. i) end
    -- crash: volumes were changed, the session never restored; the baselines are still in SavedVariables
    beacon(ns, 2, 105, 200); mix(V)
    local saved = _G.TorporSimDB
    local ns2, V2, E2 = setup()
    _G.TorporSimDB = saved
    for i = 2, 6 do E2.vol[guid(i)] = 0 end
    V2.OnVoiceLogin()
    for i = 2, 6 do eq(E2.vol[guid(i)], BASE, "crash restore " .. i) end
    eq(next(_G.TorporSimDB.voice.base), nil)
end

function T.test_baseline_never_overwritten_and_unreadable_volume_left_alone()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    beacon(ns, 2, 200, 200); mix(V) -- volume is now 0, the baseline must stay 70
    eq(_G.TorporSimDB.voice.base[guid(2)], BASE)
    local ns3, V3, E3 = setup()
    E3.readable = false
    beacon(ns3, 2, 200, 200); mix(V3)
    eq(E3.sets, 0, "no baseline, no change")
end

function T.test_restore_all_tool_and_function()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    assert(ns.Tools.reg["voice.restore"] and ns.Tools.reg["voice.restore"].kind == "action")
    ns.Tools.reg["voice.restore"].run({})
    for i = 2, 6 do eq(E.vol[guid(i)], BASE) end
end

function T.test_in_stream_gates_beacons()
    local ns, V, E = setup({ joined = false })
    eq(V.InStream(), false)
    eq(V.Tick(F.clock), 0, "not in the stream: no beacon")
    E.joined = true; F.clock = F.clock + 1
    eq(V.InStream(), true)
    assert(V.Tick(F.clock + 1) >= 1, "in the stream: beacon")
end

function T.test_join_stream_find_join_activate_and_no_auto_join()
    local ns, V, E = setup({ joined = false })
    local st = V.Stream()
    eq(st.club, 77); eq(st.id, 6); eq(st.name, "Torpor Voice")
    V.Tick(F.clock); mix(V)
    eq(E.requested + E.activated, 0, "no auto-join unless turned on")
    local ok = V.Join(); eq(ok, true); eq(E.requested, 1, "join asked")
    E.noStream = true
    eq(V.Stream(), nil); local ok2, why = V.Join(); eq(ok2, false); eq(why, "no stream")
end

function T.test_join_already_joined_channel_is_activated()
    local ns, V, E = setup({ joined = false })
    _G.C_VoiceChat.GetChannelForCommunityStream = function() return { channelID = 9, isActive = false } end
    _G.C_VoiceChat.GetChannel = function() return { channelID = 9, members = E.members } end
    V.SetOpt("autojoin", true)
    mix(V)
    eq(E.activated + E.requested, 1, "auto-join once when turned on")
    mix(V); eq(E.activated + E.requested, 1, "and not again every tick")
end

function T.test_join_tool_is_a_prepared_click_and_open_communities()
    local ns, V, E = setup({ joined = false })
    local d = ns.Tools.reg["voice.join"]
    eq(d.kind, "prepare", "joining may need a hardware click: John only prepares the button")
    local res = d.run({})
    eq(E.requested, 0, "preparing joins nothing"); res.click(); eq(E.requested, 1)
    local opened = 0
    _G.ToggleCommunitiesFrame = function() opened = opened + 1 end
    V.OpenCommunities(); eq(opened, 1)
end

function T.test_push_to_talk_once()
    local ns, V, E = setup()
    E.mode = 1 -- open mic when we start
    V.SetOpt("ptt", true)
    mix(V); eq(E.mode, 0, "push-to-talk"); eq(E.modeSets, 1)
    E.mode = 1; mix(V); eq(E.modeSets, 1, "set once: the player's later choice is kept")
    assert(E.mode ~= nil)
end

function T.test_push_to_talk_off_leaves_the_mode_alone()
    local ns, V, E = setup()
    E.mode = 1; V.SetOpt("ptt", false)
    mix(V); eq(E.modeSets, 0); eq(E.mode, 1)
end

function T.test_never_records_or_speaks()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V); mix(V)
    V.Pin("P2-Realm", true)
    eq(E.spoken, 0, "SpeakText is never called")
    local j = ns.Json.encode(_G.TorporSimDB)
    assert(not j:find("speak", 1, true) and not j:find("transcript", 1, true), "no speaker logs")
    for _, f in ipairs({ "StartRecording", "CaptureAudio", "RecordMic" }) do eq(_G.C_VoiceChat[f], nil) end
end

function T.test_tools_pin_mute_status_registered_safely()
    local ns, V, E = setup()
    local R = ns.Tools.reg
    for _, n in ipairs({ "voice.pin", "voice.mute", "voice.restore", "voice.join" }) do assert(R[n], n) end
    eq(R["voice.pin"].kind, "action"); eq(R["voice.mute"].kind, "action")
    local ok = ns.Tools.Call("voice.mute", { name = "P2-Realm", on = true })
    assert(ok, "tool call")
    eq(V.IsMuted("P2-Realm"), true)
    local st = R["voice.status"].run({})
    eq(st.inStream, true)
end

-- review round 1
function T.test_join_enforces_push_to_talk_before_activating()
    local ns, V, E = setup({ joined = false })
    E.mode = 1
    local seen
    _G.C_VoiceChat.RequestJoinAndActivateCommunityStreamChannel = function() seen = E.mode; E.requested = E.requested + 1 end
    eq(V.Join(), true); eq(E.requested, 1)
    eq(seen, 0, "push-to-talk set before the join call")
end

function T.test_voice_login_restores_stored_baselines_only_and_keeps_player_volumes()
    local ns, V, E = setup()
    for i = 2, 6 do E.vol[guid(i)] = 37 end -- set by the player in Blizzard's UI
    _G.TorporSimDB = nil
    V.OnVoiceLogin()
    for i = 2, 6 do eq(E.vol[guid(i)], 37, "no baseline: untouched " .. i) end
    E.vol[guid(2)] = 40; _G.TorporSimDB = { voice = { base = { [guid(2)] = 55 }, pin = {}, mute = {}, opt = {} } }
    V.OnVoiceLogin()
    eq(E.vol[guid(2)], 55, "a stored baseline wins")
    eq(E.vol[guid(3)], 37, "others untouched")
end

function T.test_pin_mute_tables_are_capped_and_keys_truncated()
    local ns, V = setup()
    for i = 1, 250 do V.Pin("Name" .. i) end
    local n = 0; for _ in pairs(_G.TorporSimDB.voice.pin) do n = n + 1 end
    eq(n, 200, "capped")
    eq(V.IsPinned("Name1"), false, "oldest dropped"); eq(V.IsPinned("Name250"), true)
    for i = 1, 250 do V.Mute("M" .. i) end
    n = 0; for _ in pairs(_G.TorporSimDB.voice.mute) do n = n + 1 end
    eq(n, 200, "mute capped")
    local long = string.rep("x", 100)
    V.Pin(long)
    eq(V.IsPinned(long), true)
    for k in pairs(_G.TorporSimDB.voice.pin) do assert(#k <= 60, "key too long") end
end

function T.test_partial_voice_table_is_safe()
    local ns, V = setup()
    _G.TorporSimDB = { voice = { base = {} } }
    eq(V.Opt("floor"), 0); eq(V.IsPinned("a"), false); eq(V.IsMuted("a"), false)
    assert(V.SetOpt("floor", 10)); eq(V.Opt("floor"), 10)
    local d = _G.TorporSimDB.voice
    assert(type(d.pin) == "table" and type(d.mute) == "table" and type(d.opt) == "table" and type(d.base) == "table")
end

function T.test_set_opt_type_checks()
    local ns, V = setup()
    eq(V.SetOpt("ptt", "yes"), false); eq(V.SetOpt("layers", 1), false); eq(V.SetOpt("autojoin", "true"), false)
    eq(V.SetOpt("unknown", "x"), false); eq(V.SetOpt("unknown", "full"), true); eq(V.SetOpt("unknown", "mute"), true)
    eq(V.SetOpt("ptt", false), true); eq(V.Opt("ptt"), false)
end

function T.test_unknown_mute_is_zero_not_floor()
    local ns, V, E = setup()
    assert(V.SetOpt("floor", 30))
    beacon(ns, 3, 105, 200); mix(V)
    eq(E.vol[guid(2)], 0, "never heard from, unknown = mute")
end

function T.test_forget_clears_seen()
    local ns, V, E = setup()
    beacon(ns, 2, 105, 200); mix(V)
    V.Forget("P2-Realm")
    assert(V.SetOpt("unknown", "full"))
    F.clock = F.clock + 1; V.MixTick(F.clock)
    eq(E.vol[guid(2)], 100, "forgotten member is unknown again")
end

function T.test_cap_drops_unordered_entry_not_the_new_name()
    local ns, V = setup()
    local d = { base = {}, pin = {}, mute = {}, opt = {} }
    for i = 1, 200 do d.pin["old" .. i] = true end -- no pinOrd (older save)
    _G.TorporSimDB = { voice = d }
    V.Pin("fresh")
    eq(V.IsPinned("fresh"), true, "new name kept")
    local n = 0; for _ in pairs(d.pin) do n = n + 1 end
    eq(n, 200, "still capped")
end

function T.test_ptt_retried_on_channel_activated_when_mode_unreadable()
    local ns, V, E = setup({ joined = false })
    local real = _G.C_VoiceChat.GetCommunicationMode
    _G.C_VoiceChat.GetCommunicationMode = function() end
    eq(V.Join(), true); eq(E.modeSets, 0)
    _G.C_VoiceChat.GetCommunicationMode = real
    E.mode = 1
    E.joined = true
    V.OnChannelActivated()
    eq(E.mode, 0, "push-to-talk applied once the mode is readable")
end

function T.test_channel_activated_without_consent_leaves_mode_alone()
    local ns, V, E = setup({ joined = false })
    E.mode = 1
    local get = ns.Consent.Get
    ns.Consent.Get = function() return false end
    V.OnChannelActivated()
    ns.Consent.Get = get
    eq(E.mode, 1, "mode untouched without voice consent")
end

function T.test_opt_falls_back_to_default_on_wrong_type()
    local ns, V = setup()
    _G.TorporSimDB = { voice = { base = {}, pin = {}, mute = {}, opt = { ptt = "no", floor = "x", unknown = "bogus", layers = 1 } } }
    eq(V.Opt("ptt"), true); eq(V.Opt("floor"), 0); eq(V.Opt("unknown"), "mute"); eq(V.Opt("layers"), true)
end

function T.test_prune_keeps_seen_so_silent_peer_drops_to_floor()
    local ns, V, E = setup()
    assert(V.SetOpt("floor", 30))
    beacon(ns, 2, 105, 200); mix(V)
    F.clock = F.clock + 61
    V.Prune(F.clock)
    mix(V)
    eq(E.vol[guid(2)], 30, "heard once, silent 60 s: the floor, not mute")
end

return F.wrap(T)
