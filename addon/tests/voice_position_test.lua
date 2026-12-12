-- Voice.lua sync part (F302): Comm kind V position beacons (GUILD presence, WHISPER to <= 6 near peers, GUILD crowd mode), layer tags from
-- Layer.lua (F051), stale-position rules (2 s extrapolate, freeze, 60 s drop), leave beacon, sender-GUID binding, caps. Spec:
-- torpor-specs/specs/proximity-voice.md (F302). Units, GUIDs, timers, the roster and the chat API are fakes.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function guid(n) return string.format("Player-4395-%08X", n) end
-- roster row: name, rank, rankIndex, level, class, zone, note, officernote, online, status, classFile, achPts, achRank, mobile, canSoR, rep, GUID
local function row(name, g) return { name, "R", 2, 60, "Shaman", "Elwynn Forest", "", "", true, 0, "SHAMAN", 0, 0, false, false, 0, g } end
local function setup(opts)
    opts = opts or {}
    local ns = F.setup()
    F.units, F.timers, F.whispers, F.pos, F.lock, F.map = { player = { guid = guid(1), player = true } }, {}, {}, { player = { 100, 200, 0, 1 } }, false, 1429
    _G.issecretvalue = function(v) return rawequal(v, F.Mock.SECRET) end
    _G.UnitPosition = function(u) local p = F.pos[u]; if p then return p[1], p[2], p[3], p[4] end end
    _G.UnitGUID = function(u) return (F.units[u] or {}).guid end
    _G.UnitExists = function(u) return F.units[u] ~= nil end
    _G.UnitIsPlayer = function(u) return (F.units[u] or {}).player == true end
    _G.UnitPlayerControlled = function() return false end
    _G.C_Map = { GetBestMapForUnit = function() return F.map end }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return F.lock end }
    _G.C_Timer = { After = function(s, fn) F.timers[#F.timers + 1] = { at = F.clock + s, fn = fn } end }
    F.roster = { row("Me-Realm", guid(1)) }
    F.names = {}
    for i = 2, (opts.n or 9) do local nm = "P" .. i .. "-Realm"; F.roster[#F.roster + 1] = row(nm, guid(i)); F.names[#F.names + 1] = nm end
    _G.GetNumGuildMembers = function() return #F.roster end
    _G.GetGuildRosterInfo = function(i) local r = F.roster[i]; if r then return unpack(r) end end
    ns.Comm.RefreshRoster()
    ns.Comm.rawTo = function(text, dist, target) F.whispers[#F.whispers + 1] = { text = text, dist = dist, to = target }; return true end
    if opts.consent ~= false then ns.Consent.Set("voice", true); ns.Consent.Set("net", true) end
    -- F303: the lane only runs while I am in the "Torpor Voice" guild stream
    _G.C_Club = { GetGuildClubId = function() return 77 end, GetStreams = function() return { { streamId = 6, name = "Torpor Voice" } } end }
    _G.C_VoiceChat = { GetChannelForCommunityStream = function() return { channelID = 9, isActive = true } end, GetActiveChannelID = function() return 9 end }
    assert(loadfile(F.Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Layer.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/Voice.lua"))("TorporSim", ns)
    return ns, ns.Voice
end
local function body(g, x, y, extra)
    extra = extra or {}
    return string.format("1;%.1f;%.1f;%d;%s;%s;%.1f;%.1f;%s", x, y, extra.inst or 1, g, extra.tags or "-", extra.vx or 0, extra.vy or 0, extra.tier or "g")
end
local function hear(ns, from, text, ch) ns.Comm.OnAddonMsg("TorporSim", text, ch or "GUILD", from) end
local function frame(b) return "1|V|abcd1234|1|1|" .. b end
local function guildFrames() local n = 0; for _, t in ipairs(F.sent) do if t:find("|V|", 1, true) then n = n + 1 end end; return n end
local function lastBody(list) local t = list[#list]; t = type(t) == "table" and t.text or t; return t and t:match("^1|V|%w+|1|1|(.*)$") end

function T.test_encode_parse_roundtrip_and_ranges()
    local ns, V = setup()
    local b = V.Encode({ x = 1234.56, y = -78.9, inst = 530, guid = guid(1), tags = { "1429:5678" }, vx = 4.5, vy = -1, tier = "w" })
    local e = assert(V.Parse(b))
    eq(e.inst, 530); eq(e.guid, guid(1)); eq(e.tier, "w"); eq(e.tags[1], "1429:5678"); assert(math.abs(e.x - 1234.6) < 0.06, "x")
    for _, bad in ipairs({ "1;1e9;0;1;" .. guid(1) .. ";-;0;0;g", "1;0;0;-5;" .. guid(1) .. ";-;0;0;g", "1;0;0;1;" .. guid(1) .. ";-;999;0;g",
        "1;0;0;1;" .. guid(1) .. ";-;0;0;x", "garbage", "1;0;0;1;Pet-1;-;0;0;g", ("1;0;0;1;" .. guid(1) .. ";" .. ("1:1,"):rep(5) .. ";0;0;g") }) do
        assert(not V.Parse(bad), "rejected: " .. bad)
    end
end

function T.test_kind_V_registered_one_frame_and_allowed_in_instance()
    local ns, V = setup()
    eq(ns.Codec.MAX_CHUNKS.V, 1); eq(ns.Comm.INSTANCE_OK.V, true, "leave beacon goes out inside an instance")
end

function T.test_sender_guid_binding()
    local ns, V = setup()
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200)))
    eq(#V.Peers(F.clock), 1, "bound sender accepted")
    hear(ns, "P3-Realm", frame(body(guid(2), 110, 200))) -- P3 claims P2's GUID
    hear(ns, "P4-Realm", frame(body(guid(9), 110, 200))) -- P4 claims someone else's GUID
    eq(#V.Peers(F.clock), 1, "wrong GUID dropped")
    hear(ns, "P2-Realm", frame(body(guid(5), 111, 200))) -- one sender, one GUID
    eq(V.Peers(F.clock)[1].guid, guid(2), "a sender may only speak for its own GUID")
end

function T.test_needs_consent_and_guild_membership()
    local ns, V = setup({ consent = false })
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200)))
    eq(#V.Peers(F.clock), 0, "no consent: ignored")
    ns.Consent.Set("voice", true)
    hear(ns, "Stranger-Realm", frame(body(guid(2), 110, 200)))
    hear(ns, "Stranger-Realm", frame(body(guid(2), 110, 200)), "WHISPER")
    eq(#V.Peers(F.clock), 0, "non-guild: dropped, GUILD and WHISPER")
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200)), "WHISPER")
    eq(#V.Peers(F.clock), 1, "guild whisper accepted")
    hear(ns, "P3-Realm", "1|H|abcd1234|1|1|4.20.0;;0", "WHISPER")
    eq(ns.Comm.stats.dropped.channel, 1, "no other kind over WHISPER")
end

function T.test_leave_beacon_removes_peer()
    local ns, V = setup()
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200)))
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200, { tier = "l" })))
    eq(#V.Peers(F.clock), 0)
end

function T.test_stale_rules_extrapolate_freeze_drop()
    local ns, V = setup()
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200, { vx = 5 })))
    local t0 = F.clock
    local p = V.Peers(t0 + 1)[1]
    eq(p.state, "live"); assert(math.abs(p.x - 115) < 0.01, "extrapolated 1 s")
    p = V.Peers(t0 + 30)[1]
    eq(p.state, "frozen", "after 2 s the volumes freeze"); assert(math.abs(p.x - 120) < 0.01, "extrapolation capped at 2 s: " .. p.x)
    eq(#V.Peers(t0 + 61), 0, "silent more than 60 s: dropped")
end

function T.test_peer_table_capped()
    local ns, V = setup({ n = 2 })
    V.MAX_PEERS = 3
    for i = 1, 6 do F.roster[#F.roster + 1] = row("X" .. i .. "-Realm", guid(100 + i)) end
    ns.Comm.RefreshRoster()
    for i = 1, 6 do hear(ns, "X" .. i .. "-Realm", frame(body(guid(100 + i), 110, 200))) end
    eq(#V.Peers(F.clock), 3)
end

function T.test_layer_tags_from_layer_hint()
    local ns, V = setup()
    local L = ns.Layer
    F.units.target = { guid = "Creature-0-1234-0-5678-448-93B8CB1C46" }
    L.Sample("target")
    local e = assert(V.Parse(V.Encode(V.Me(F.clock))))
    eq(e.tags[1], "1429:5678", "the F051 key with its zone")
    hear(ns, "P2-Realm", frame(body(guid(2), 110, 200, { tags = "1429:5678" })))
    hear(ns, "P3-Realm", frame(body(guid(3), 110, 200, { tags = "1429:9999" })))
    hear(ns, "P4-Realm", frame(body(guid(4), 110, 200, { tags = "1453:9999" })))
    hear(ns, "P5-Realm", frame(body(guid(5), 110, 200)))
    eq(V.Layer("P2-Realm"), "same"); eq(V.Layer("P3-Realm"), "other", "same zone, other key")
    eq(V.Layer("P4-Realm"), nil, "another zone's key is no evidence"); eq(V.Layer("P5-Realm"), nil, "unknown stays audible")
end

function T.test_guild_presence_interval_scales_with_budget()
    local ns, V = setup()
    eq(V.GuildInterval(10), 20, "floor 20 s"); eq(V.GuildInterval(180), 30, "6 msg/s budget"); eq(V.GuildInterval(900), 45, "cap 45 s")
end

function T.test_tick_sends_guild_presence_then_waits()
    local ns, V = setup()
    V.Tick(F.clock); ns.Comm.Pump(F.clock)
    eq(guildFrames(), 1, "first presence beacon")
    local b = V.Parse(lastBody(F.sent)); eq(b.tier, "g"); eq(b.guid, guid(1))
    F.clock = F.clock + 10; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 1, "not before 20 s")
    F.clock = F.clock + 15; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 2)
end

function T.test_no_beacon_without_consent_or_guild()
    local ns, V = setup({ consent = false })
    V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 0); eq(#F.whispers, 0)
end

function T.test_whispers_to_six_nearest_with_drift_rule()
    local ns2, V2 = setup({ n = 12 })
    for i = 2, 6 do hear(ns2, "P" .. i .. "-Realm", frame(body(guid(i), 100 + i * 3, 200))) end
    hear(ns2, "P7-Realm", frame(body(guid(7), 100 + 200, 200))) -- 200 yd: out of whisper range
    V2.Tick(F.clock)
    eq(#F.whispers, 5, "one whisper per near peer, none to the far one")
    for _, w in ipairs(F.whispers) do eq(w.dist, "WHISPER"); assert(w.to ~= "P7-Realm") end
    eq(V2.Parse(lastBody(F.whispers)).tier, "w")
    F.whispers = {}
    F.clock = F.clock + 1; V2.Tick(F.clock); eq(#F.whispers, 0, "idle and no drift: wait")
    F.pos.player = { 104, 200, 0, 1 }; F.clock = F.clock + 1; V2.Tick(F.clock)
    eq(#F.whispers, 5, "drift over 2.5 yd: beacons again")
    F.whispers = {}
    F.pos.player = { 105, 200, 0, 1 }; F.clock = F.clock + 1; V2.Tick(F.clock); eq(#F.whispers, 0, "moving but under 2.5 yd and 4 s")
    F.pos.player = { 106, 200, 0, 1 }; F.clock = F.clock + 3; V2.Tick(F.clock); eq(#F.whispers, 5, "moving: every 4 s")
    F.whispers = {}
    F.clock = F.clock + 5; V2.Tick(F.clock); eq(#F.whispers, 0, "now idle: 8 s")
    F.clock = F.clock + 4; V2.Tick(F.clock); eq(#F.whispers, 5, "idle: every 8 s")
end

function T.test_at_most_six_whisper_targets()
    local ns, V = setup({ n = 9 })
    V.CROWD_ON = 99 -- keep out of crowd mode for this check
    for i = 2, 9 do hear(ns, "P" .. i .. "-Realm", frame(body(guid(i), 100 + i, 200))) end
    V.Tick(F.clock)
    eq(#F.whispers, 6); for _, w in ipairs(F.whispers) do assert(w.to ~= "P9-Realm" and w.to ~= "P8-Realm", "the two farthest get none") end
end

function T.test_crowd_mode_hysteresis()
    local ns, V = setup({ n = 12 })
    for i = 2, 8 do hear(ns, "P" .. i .. "-Realm", frame(body(guid(i), 100 + i, 200))) end -- 7 near
    V.Tick(F.clock); ns.Comm.Pump(F.clock)
    eq(V.Tier(), "c", "more than 6 near: crowd"); eq(#F.whispers, 0, "no whispers in crowd mode"); eq(V.Parse(lastBody(F.sent)).tier, "c")
    F.clock = F.clock + 1
    for i = 2, 3 do V.Forget("P" .. i .. "-Realm") end -- 5 near left
    V.Tick(F.clock); eq(V.Tier(), "c", "5 near: still crowd")
    V.Forget("P4-Realm"); F.clock = F.clock + 1; V.Tick(F.clock); eq(V.Tier(), "w", "4 near: back to whispers")
end

function T.test_lockdown_sends_nothing_then_one_fresh_beacon()
    local ns, V = setup()
    V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 1)
    F.lock = true
    F.clock = F.clock + 40; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 1, "locked: nothing")
    F.lock = false
    F.clock = F.clock + 1; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 2, "lockdown ended: a fresh beacon at once")
end

function T.test_instance_sends_one_leave_and_stops()
    local ns, V = setup()
    V.Tick(F.clock); ns.Comm.Pump(F.clock)
    F.pos.player = nil; F.instance = true
    F.clock = F.clock + 1; V.Tick(F.clock); ns.Comm.Pump(F.clock)
    eq(V.Parse(lastBody(F.sent)).tier, "l", "leave beacon"); eq(guildFrames(), 2)
    F.clock = F.clock + 60; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 2, "nothing more while UnitPosition is nil")
    F.pos.player = { 100, 200, 0, 1 }; F.instance = false
    F.clock = F.clock + 1; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 3, "back in the world: presence again")
end

function T.test_leave_on_demand()
    local ns, V = setup()
    V.Tick(F.clock); ns.Comm.Pump(F.clock)
    V.Leave(); ns.Comm.Pump(F.clock)
    eq(V.Parse(lastBody(F.sent)).tier, "l")
end

function T.test_whisper_token_bucket()
    local ns, V = setup({ n = 9 })
    V.CROWD_ON = 99
    for i = 2, 9 do hear(ns, "P" .. i .. "-Realm", frame(body(guid(i), 100 + i, 200))) end
    V.BURST = 4
    V.Tick(F.clock); eq(#F.whispers, 4, "bucket empty after BURST whispers")
end

function T.test_same_instance_only_counts_as_near()
    local ns, V = setup()
    hear(ns, "P2-Realm", frame(body(guid(2), 105, 200, { inst = 530 })))
    eq(#V.Near(F.clock), 0, "another map instance is never near")
end

function T.test_group_member_read_locally()
    local ns, V = setup()
    F.pos.party1 = { 130, 200, 0, 1 }
    F.units.party1 = { guid = guid(2), player = true }
    _G.IsInGroup = function() return true end; _G.IsInRaid = function() return false end; _G.GetNumGroupMembers = function() return 2 end
    _G.UnitFullName = function(u) if u == "party1" then return "P2", "Realm" end; return "Me", "Realm" end
    local x, y, inst = V.GroupPosition("P2-Realm")
    eq(x, 130); eq(inst, 1)
end

function T.test_john_tools_and_privacy()
    local ns, V = setup()
    local TL = ns.Tools
    assert(TL.reg["voice.status"] and TL.reg["voice.near"] and TL.reg["voice.refresh"], "tools registered")
    eq(TL.reg["voice.status"].kind, "read"); eq(TL.reg["voice.refresh"].kind, "action")
    hear(ns, "P2-Realm", frame(body(guid(2), 105, 200)))
    local st = TL.reg["voice.status"].run({})
    eq(st.on, true); eq(st.peers, 1)
    local n = TL.reg["voice.near"].run({})
    eq(n[1].name, "P2-Realm"); eq(n[1].band, "near")
    assert(not ns.Json.encode(_G.TorporSimDB):find("P2", 1, true), "positions and peers are never saved")
end

function T.test_instance_flag_alone_stops_beacons_and_only_leave_passes_pump()
    local ns, V = setup()
    V.Tick(F.clock) -- queued, not yet pumped
    F.instance = true; F.clock = F.clock + 1 -- UnitPosition still answers: IsInInstance alone must count
    V.Tick(F.clock); ns.Comm.Pump(F.clock)
    eq(guildFrames(), 1, "only the leave beacon left the instance")
    eq(V.Parse(lastBody(F.sent)).tier, "l", "the queued presence beacon did not go out")
    F.clock = F.clock + 60; V.Tick(F.clock); ns.Comm.Pump(F.clock); eq(guildFrames(), 1)
end

function T.test_speed_clamp_and_teleport()
    local ns, V = setup()
    V.Me(F.clock)
    F.pos.player = { 130, 200, 0, 1 }; F.clock = F.clock + 1; eq(V.Me(F.clock).vx, 30, "30 yd/s kept")
    F.pos.player = { 190, 200, 0, 1 }; F.clock = F.clock + 1; eq(V.Me(F.clock).vx, 45, "60 yd/s clamped")
    F.pos.player = { 1190, 200, 0, 1 }; F.clock = F.clock + 1; eq(V.Me(F.clock).vx, 0, "teleport: no speed")
end

function T.test_consent_off_forgets_peers_and_whisper_state()
    local ns, V = setup()
    hear(ns, "P2-Realm", frame(body(guid(2), 105, 200)))
    V.Tick(F.clock); assert(next(V.state.whisper), "whisper state kept while on")
    ns.Consent.Set("voice", false); V.Tick(F.clock + 1)
    eq(#V.Peers(F.clock), 0); eq(next(V.state.whisper), nil)
end

function T.test_refused_whisper_costs_no_token()
    local ns, V = setup()
    V.CROWD_ON = 99
    hear(ns, "P2-Realm", frame(body(guid(2), 105, 200)))
    V.BURST = 2
    ns.Comm.rawTo = function() return false end -- the client refuses
    V.Tick(F.clock); V.Tick(F.clock + 0.01); V.Tick(F.clock + 0.02)
    ns.Comm.rawTo = function(text, dist, target) F.whispers[#F.whispers + 1] = { text = text, to = target }; return true end
    V.Tick(F.clock + 0.03)
    eq(#F.whispers, 1, "refusals did not drain the bucket")
end

function T.test_v_beacons_do_not_starve_other_kinds()
    local ns, V = setup({ n = 2 })
    for i = 1, 300 do F.roster[#F.roster + 1] = row("S" .. i .. "-Realm", guid(1000 + i)) end
    ns.Comm.RefreshRoster()
    for r = 1, 3 do for i = 1, 300 do hear(ns, "S" .. i .. "-Realm", frame(body(guid(1000 + i), 105, 200))) end end -- 900 V frames in a minute
    hear(ns, "P2-Realm", "1|H|abcd1234|1|1|4.20.0;;0")
    assert(ns.Comm.peers["P2-Realm"], "a hello still gets in after the V flood")
    assert(ns.Comm.stats.dropped.rate, "the V flood was capped on its own window")
end

function T.test_v_dropped_before_counting_when_voice_off()
    local ns, V = setup({ consent = false })
    ns.Consent.Set("net", true)
    for i = 1, 500 do hear(ns, "P2-Realm", frame(body(guid(2), 105, 200))) end
    hear(ns, "P3-Realm", "1|H|abcd1234|1|1|4.20.0;;0")
    assert(ns.Comm.peers["P3-Realm"], "voice off: V never touches the shared window")
end

function T.test_peer_key_same_across_lanes()
    local ns, V = setup()
    hear(ns, "P2-Realm", frame(body(guid(2), 105, 200)))
    hear(ns, "P2", frame(body(guid(2), 106, 200)), "WHISPER")
    eq(#V.Peers(F.clock), 1, "one peer whatever the realm suffix"); eq(V.Peers(F.clock)[1].x, 106, "the whisper updated it")
end

function T.test_no_whisper_to_offline_member()
    local ns, V = setup()
    F.roster[2][9] = false; ns.Comm.RefreshRoster() -- P2 offline
    hear(ns, "P2-Realm", frame(body(guid(2), 105, 200)))
    V.Tick(F.clock); eq(#F.whispers, 0)
end

function T.test_consent_off_sends_leave_first()
    local ns, V = setup()
    V.Tick(F.clock); ns.Comm.Pump(F.clock); F.sent = {}
    ns.Consent.Set("voice", false)
    eq(guildFrames(), 1, "the leave beacon went out before the consent flipped")
    eq(V.Parse(lastBody(F.sent)).tier, "l")
end

return F.wrap(T)
