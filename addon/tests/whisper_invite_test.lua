-- 4.20 F180: whisper keyword invite for guildmates and friends (QoL.lua). Opt-in, never strangers.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local W
local function sns(o)
    o = o or {}
    Mock.reset()
    W = { calls = {}, combat = false, lock = false, t = 100, guild = o.guild or {}, friends = o.friends or {}, bnet = o.bnet or {}, grp = o.grp }
    _G.InCombatLockdown = function() return W.combat end
    _G.print = function() end
    _G.GetTime = function() return W.t end
    _G.UnitName = function(u) if u == "player" then return "Me", "Myself" end end
    _G.IsInGroup = function() return W.grp ~= nil end
    _G.UnitIsGroupLeader = function() return W.grp == "leader" end
    _G.UnitIsGroupAssistant = function() return false end
    _G.UnitInParty = function() return false end
    _G.C_PartyInfo = { InviteUnit = function(n) W.calls[#W.calls + 1] = "Invite:" .. n end }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return W.lock end }
    _G.C_GuildInfo = { MemberExistsByName = function(n) return W.guild[n] == true end }
    _G.C_FriendList = { IsFriend = function(g) return W.friends[g] == true end }
    _G.C_BattleNet = { GetAccountInfoByGUID = function(g) return W.bnet[g] and { accountName = "x" } or nil end,
        GetAccountInfoByID = function(id) local c = W.bnet[id]; return c and { gameAccountInfo = { characterName = c, realmName = "R", clientProgram = "WoW", playerGuid = "Player-9-" .. c } } end }
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "Tools", "QoL")
    _G.CreateFrame = cf
    return ns.QoL, ns
end
local function log() return table.concat(W.calls, ",") end
local function whisper(Q, msg, who, guid) Q.OnEvent("CHAT_MSG_WHISPER", msg, who, "", "", who, "", 0, 0, "", 0, 1, guid or "Player-1-X") end

function T.test_off_by_default() local Q = sns({ guild = { ["Bob-Realm"] = true, Bob = true } }); whisper(Q, "inv", "Bob-Realm"); eq(log(), ""); eq(Q.Get("whisperInvite"), false) end
function T.test_guildmate_inv_and_layer()
    local Q = sns({ guild = { ["Bob-Realm"] = true, Bob = true } }); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Bob-Realm"); eq(log(), "Invite:Bob-Realm")
    W.t = 103; whisper(Q, " Layer! ", "Bob-Realm"); eq(log(), "Invite:Bob-Realm,Invite:Bob-Realm")
end
function T.test_stranger_never_invited()
    local Q = sns(); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Rando-Realm", "Player-1-R"); eq(log(), "")
end
function T.test_other_text_ignored()
    local Q = sns({ guild = { ["Bob-Realm"] = true, Bob = true } }); Q.Set("whisperInvite", true)
    whisper(Q, "can you invite me later", "Bob"); whisper(Q, "invade", "Bob"); eq(log(), "")
end
function T.test_friend_by_guid()
    local Q = sns({ friends = { ["Player-1-F"] = true } }); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Fay", "Player-1-F"); eq(log(), "Invite:Fay")
end
function T.test_combat_and_lockdown_block()
    local Q = sns({ guild = { ["Bob-Realm"] = true, Bob = true } }); Q.Set("whisperInvite", true)
    W.combat = true; whisper(Q, "inv", "Bob"); W.combat = false; W.lock = true; whisper(Q, "inv", "Bob"); eq(log(), "")
end
function T.test_secret_dropped()
    local Q = sns({ guild = { ["Bob-Realm"] = true, Bob = true } }); Q.Set("whisperInvite", true)
    whisper(Q, "SECRET", "Bob"); whisper(Q, "inv", "SECRET"); eq(log(), "")
end
function T.test_shared_lock_2s()
    local Q, ns = sns({ guild = { Bob = true, Cy = true } }); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Bob"); W.t = 101; whisper(Q, "inv", "Cy"); eq(log(), "Invite:Bob", "second inside 2 s refused")
    eq(ns.ActionLock.Try(), false, "other controls share the lock")
    W.t = 102.5; eq(ns.ActionLock.Try(), true); eq(ns.ActionLock.Try(), false)
end
function T.test_lock_starts_only_when_sent()
    local Q, ns = sns(); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Rando", "Player-1-R"); eq(ns.ActionLock.Ready(), true, "a refusal does not start the lock")
end
function T.test_group_member_not_leader_skipped()
    local Q = sns({ guild = { ["Bob-Realm"] = true, Bob = true }, grp = "member" }); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Bob"); eq(log(), "")
    W.grp = "leader"; whisper(Q, "inv", "Bob"); eq(log(), "Invite:Bob")
end
function T.test_bnet_whisper()
    local Q = sns({ bnet = { [7] = "Nat" } }); Q.Set("whisperInvite", true)
    Q.OnEvent("BN_CHAT_MSG_WHISPER", "inv", "Nat#1", "", "", "", "", 0, 0, "", 0, 1, "", 7); eq(log(), "Invite:Nat-R")
    local Q2 = sns({ bnet = {} }); Q2.Set("whisperInvite", true)
    Q2.OnEvent("BN_CHAT_MSG_WHISPER", "inv", "Z#1", "", "", "", "", 0, 0, "", 0, 1, "", 8); eq(log(), "", "unknown account")
end
function T.test_same_short_name_other_realm_not_invited()
    local Q = sns({ guild = { Bob = true } }); Q.Set("whisperInvite", true)
    whisper(Q, "inv", "Bob-OtherRealm", "Player-2-Z"); eq(log(), "", "guildmate Bob is not Bob-OtherRealm")
end
function T.test_name_only_friend_path()
    local Q = sns(); Q.Set("whisperInvite", true)
    _G.C_FriendList.GetFriendInfo = function(n) if n == "Fay-Realm" then return { name = n } end end
    whisper(Q, "inv", "Fay-Realm", "Player-3-F"); eq(log(), "Invite:Fay-Realm")
    whisper(Q, "inv", "Fay-Other", "Player-3-G"); eq(log(), "Invite:Fay-Realm", "other realm same short name")
end
function T.test_target_already_in_group_skipped()
    local Q = sns({ guild = { Bob = true } }); Q.Set("whisperInvite", true)
    _G.UnitInParty = function(n) return n == "Bob" end
    whisper(Q, "inv", "Bob"); eq(log(), "")
end
function T.test_existing_action_lock_kept()
    local Q, ns = sns()
    local mine = { Ready = function() return true end, Start = function() end, Try = function() return "mine" end }
    ns.ActionLock = mine
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    assert(loadfile(Mock.addon_dir .. "/QoL.lua"))("TorporSim", ns)
    _G.CreateFrame = cf
    eq(ns.ActionLock, mine); eq(ns.ActionLock.Try(), "mine", "own lock functions kept")
end
-- real Comm.InGuild matches by the short name with the realm stripped (Comm.lua rosterShort)
local function looseComm(ns, roster) ns.Comm = ns.Comm or {}; ns.Comm.InGuild = function(n) return roster[(tostring(n):match("^[^-]+"))] == true end end
function T.test_loose_comm_namesake_other_realm_not_invited()
    local Q, ns = sns(); Q.Set("whisperInvite", true); looseComm(ns, { Bob = true }); _G.GetRealmName = function() return "Realm" end
    whisper(Q, "inv", "Bob-OtherRealm", "Player-2-Z"); eq(log(), "", "namesake from another realm")
end
function T.test_same_realm_guildmate_invited_with_loose_comm()
    local Q, ns = sns({ guild = { Bob = true } }); Q.Set("whisperInvite", true); looseComm(ns, { Bob = true }); _G.GetRealmName = function() return "Realm" end
    whisper(Q, "inv", "Bob-Realm", "Player-2-B"); eq(log(), "Invite:Bob-Realm")
end
function T.test_john_can_only_switch_off()
    local Q, ns = sns()
    local TL = ns.Tools
    eq(TL.reg["qol.whisper_keywords"], nil, "no enabling tool")
    assert(TL.reg["qol.whisper_keywords_off"] and TL.reg["qol.whisper_keywords_off"].kind == "action")
    assert(TL.reg["qol.whisper_status"] and TL.reg["qol.whisper_status"].kind == "read")
    Q.Set("whisperInvite", true); eq(TL.reg["qol.whisper_status"].run({}).on, true)
    TL.reg["qol.whisper_keywords_off"].run({}); eq(Q.Get("whisperInvite"), false)
end
return T
