-- F220: Comm sender bound to a GUID (guild roster / group units), the party/raid lane (works in instances, never in chat lockdown,
-- coalesced after combat), leader/assist authority for kinds that edit your plan, per-sender claim caps.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- guild roster rows with a GUID in the 17th return (GetGuildRosterInfo)
local function guildRows(rows)
    F.members = rows
    _G.GetNumGuildMembers = function() return #rows end
    _G.GetGuildRosterInfo = function(i) local r = rows[i]; if not r then return end
        return r[1], nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, r[2] end
end
-- group: units -> {name, realm, guid, lead, assist}
local function group(units, raid)
    _G.IsInGroup = function() return #units > 0 end
    _G.IsInRaid = function() return raid == true end
    _G.GetNumGroupMembers = function() return #units + 1 end
    local by = { player = { "Me", "Realm", "Player-1-ME" } }
    for i, u in ipairs(units) do by[(raid and "raid" or "party") .. i] = u end
    _G.UnitExists = function(u) return by[u] ~= nil end
    _G.UnitFullName = function(u) local r = by[u]; if r then return r[1], r[2] end end
    _G.UnitName = function(u) local r = by[u or "player"]; if r then return r[1] end end
    _G.UnitGUID = function(u) local r = by[u]; return r and r[3] end
    _G.UnitIsGroupLeader = function(u) return by[u] and by[u].lead or false end
    _G.UnitIsGroupAssistant = function(u) return by[u] and by[u].assist or false end
end
local function setup()
    local ns = F.setup()
    guildRows({ { "Me-Realm", "Player-1-ME" }, { "Alice-Realm", "Player-1-A" }, { "Bob-Realm", F.Mock.SECRET }, { "Cy-Realm", nil } })
    ns.Comm.RefreshRoster()
    ns.Codec.MAX_CHUNKS.Q = 1; ns.Codec.MAX_CHUNKS.R = 1
    return ns, ns.Comm
end

function T.test_guid_must_match_roster()
    local ns, C = setup()
    eq(C.GUIDOf("Alice-Realm", "GUILD"), "Player-1-A")
    eq(C.GUIDOf("Alice", "GUILD"), "Player-1-A", "short name, one match")
    eq(C.GUIDOf("Zed-Realm", "GUILD"), nil)
    local got
    C.Register("Q", function(s, p, f, guid) got = guid end, nil)
    local fr = ns.Codec.Frames("Q", "abcd1234", "x")
    C.OnAddonMsg("TorporSim", fr[1], "GUILD", "Alice-Realm")
    eq(got, "Player-1-A", "the handler gets the bound GUID")
end

function T.test_secret_guid_dropped()
    local ns, C = setup()
    local n = 0
    C.Register("Q", function() n = n + 1 end, nil)
    local fr = ns.Codec.Frames("Q", "abcd1234", "x")
    C.OnAddonMsg("TorporSim", fr[1], "GUILD", "Bob-Realm")
    eq(n, 0, "a roster entry with a secret GUID is not trusted")
    C.OnAddonMsg("TorporSim", ns.Codec.Frames("Q", "abcd1235", "x")[1], "GUILD", "Cy-Realm")
    eq(n, 1, "no GUID from the client at all: the name check as before")
end

function T.test_short_name_collision_dropped()
    local ns, C = setup()
    guildRows({ { "Ann-One", "Player-1-X" }, { "Ann-Two", "Player-2-Y" } }); C.RefreshRoster()
    eq(C.GUIDOf("Ann", "GUILD"), nil, "two Anns: the short name binds to neither")
    eq(C.GUIDOf("Ann-Two", "GUILD"), "Player-2-Y")
end

function T.test_roster_reread_only_on_count_change()
    local ns, C = setup()
    local reads = 0
    local info = _G.GetGuildRosterInfo
    _G.GetGuildRosterInfo = function(i) reads = reads + 1; return info(i) end
    C.OnEvent("GUILD_ROSTER_UPDATE"); eq(reads, 0, "same count: no re-read")
    F.members[#F.members + 1] = { "Dee-Realm", "Player-1-D" }
    C.OnEvent("GUILD_ROSTER_UPDATE"); assert(reads > 0, "count changed: re-read")
    eq(C.GUIDOf("Dee-Realm", "GUILD"), "Player-1-D")
    reads = 0; C.OnEvent("PLAYER_GUILD_UPDATE"); assert(reads > 0, "guild change: always re-read")
end

-- with "show offline" off the client lists online members only, while the total stays the same: a login must still re-read
function T.test_roster_reread_when_online_count_changes()
    local ns, C = setup()
    local online = 2
    _G.GetNumGuildMembers = function() return 10, online end
    C.OnEvent("GUILD_ROSTER_UPDATE")
    local reads = 0
    local info = _G.GetGuildRosterInfo
    _G.GetGuildRosterInfo = function(i) reads = reads + 1; return info(i) end
    C.OnEvent("GUILD_ROSTER_UPDATE"); eq(reads, 0, "nothing changed: no re-read")
    online = 3
    C.OnEvent("GUILD_ROSTER_UPDATE"); assert(reads > 0, "a guildmate came online: re-read")
end

function T.test_group_lane_members_only()
    local ns, C = setup()
    group({ { "Pat", "Other", "Player-9-P" }, { "Sec", "Realm", F.Mock.SECRET } })
    local got = {}
    C.Register("R", function(s, p, f, guid) got[#got + 1] = guid end, nil, nil, { group = true })
    local fr = function() return ns.Codec.Frames("R", ns.Codec.NewId(), "x")[1] end
    C.OnAddonMsg("TorporSim", fr(), "PARTY", "Pat-Other")
    eq(got[1], "Player-9-P", "a group member, any realm, not in my guild")
    C.OnAddonMsg("TorporSim", fr(), "PARTY", "Sec-Realm"); eq(#got, 1, "secret group GUID dropped")
    C.OnAddonMsg("TorporSim", fr(), "PARTY", "Stranger-X"); eq(#got, 1, "not in the group")
    C.OnAddonMsg("TorporSim", fr(), "GUILD", "Alice-Realm"); eq(#got, 1, "a group kind never comes on the guild lane")
    C.Register("Q", function() got[#got + 1] = "guild" end, nil)
    C.OnAddonMsg("TorporSim", ns.Codec.Frames("Q", "abcd9999", "x")[1], "PARTY", "Pat-Other"); eq(#got, 1, "a guild kind never comes on the group lane")
end

function T.test_edit_needs_leader_or_optin()
    local ns, C = setup()
    group({ { "Lead", "Realm", "Player-1-L", lead = true }, { "Pat", "Realm", "Player-1-P" } }, true)
    local got = {}
    C.Register("R", function(s) got[#got + 1] = s end, nil, nil, { group = true, authority = true })
    local fr = function() return ns.Codec.Frames("R", ns.Codec.NewId(), "x")[1] end
    C.OnAddonMsg("TorporSim", fr(), "RAID", "Pat-Realm"); eq(#got, 0, "a plain member cannot edit my plan")
    C.OnAddonMsg("TorporSim", fr(), "RAID", "Lead-Realm"); eq(#got, 1, "the leader can")
    ns.Settings = ns.Settings or {}
    _G.TorporSimDB = _G.TorporSimDB or {}; _G.TorporSimDB.groupEditsAnyone = true
    C.OnAddonMsg("TorporSim", fr(), "RAID", "Pat-Realm"); eq(#got, 2, "anyone in the group once I opted in")
end

function T.test_outside_group_never_edits()
    local ns, C = setup()
    group({})
    _G.TorporSimDB = _G.TorporSimDB or {}; _G.TorporSimDB.groupEditsAnyone = true
    local n = 0
    C.Register("R", function() n = n + 1 end, nil, nil, { group = true, authority = true })
    C.OnAddonMsg("TorporSim", ns.Codec.Frames("R", "abcd1234", "x")[1], "PARTY", "Alice-Realm")
    eq(n, 0)
end

function T.test_claim_cap_40_survives_update()
    local ns, C = setup()
    for i = 1, 40 do assert(C.Claim("Player-1-A", "p" .. i), "claim " .. i) end
    assert(not C.Claim("Player-1-A", "p41"), "41st refused")
    assert(C.Claim("Player-1-A", "p7"), "an update of a claimed key is fine")
    assert(not C.Claim("Player-1-A", "p42"), "the update did not reset the cap")
    assert(C.Claim("Player-1-B", "p1"), "per sender")
end

function T.test_group_send_lane_and_combat_coalesced()
    local ns, C = setup()
    group({ { "Pat", "Other", "Player-9-P" } }, true)
    local sent = {}
    C.rawTo = function(text, dist) sent[#sent + 1] = dist; return true end
    C.Register("R", function() end, nil, nil, { group = true })
    F.instance = true
    eq(C.SendGroup("R", "a") ~= nil, true); eq(sent[1], "RAID", "raid lane, inside an instance too")
    F.combat = true
    C.SendGroup("R", "b"); C.SendGroup("R", "c")
    eq(#sent, 1, "nothing in combat")
    F.combat = false
    C.OnEvent("PLAYER_REGEN_ENABLED")
    eq(#sent, 2, "the last value once after combat")
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return true end }
    eq(C.SendGroup("R", "d"), nil, "never in chat lockdown")
    eq(#sent, 2)
    group({})
    _G.C_ChatInfo = nil
    eq(C.SendGroup("R", "e"), nil, "no group, no send")
end

return F.wrap(T)
