-- 4.20 F088: stranger duel / party-invite decliner and party-only quest-share accept (QoL.lua, spec naowh-questing-small.md section 1).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local W
local function sns(o)
    o = o or {}
    Mock.reset()
    W = { calls = {}, combat = false, guild = o.guild or {}, friends = o.friends or {}, bnet = o.bnet or {}, party = o.party or {}, finder = o.finder }
    _G.InCombatLockdown = function() return W.combat end
    _G.print = function() end
    _G.UnitName = function(u) if u == "player" then return "Me", "Myself" end end
    _G.UnitInParty = function(n) return W.party[n] == true end
    _G.DeclineGroup = (not o.noDecline) and function() W.calls[#W.calls + 1] = "DeclineGroup" end or nil
    _G.CancelDuel = (not o.noCancel) and function() W.calls[#W.calls + 1] = "CancelDuel" end or nil
    _G.ConfirmAcceptQuest = function() W.calls[#W.calls + 1] = "ConfirmAcceptQuest" end
    _G.StaticPopup_Hide = function(w) W.calls[#W.calls + 1] = "Hide:" .. w end
    _G.C_GuildInfo = { MemberExistsByName = function(n) return W.guild[n] == true end }
    _G.C_FriendList = { IsFriend = function(g) return W.friends[g] == true end }
    _G.C_BattleNet = { GetAccountInfoByGUID = function(g) return W.bnet[g] and { accountName = "x" } or nil end }
    W.refArgs = {}
    _G.GetInviteReferralInfo = o.referral and function(g) W.refArgs[#W.refArgs + 1] = g; return g and nil, nil, nil, true end or nil
    -- gamepad support is on in both cases; only the gamepad interface style (o.pad) counts as gamepad mode (4.20.1)
    _G.C_GamePad = { IsEnabled = function() return true end }
    _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return o.pad and 1 or 0 end }
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "Tools", "QoL")
    _G.CreateFrame = cf
    return ns.QoL, ns
end
local function on(Q) Q.Set("strangerDuel", true); Q.Set("strangerInvite", true); Q.Set("questShare", true) end
local function log() return table.concat(W.calls, ",") end

function T.test_stranger_duel_declined()
    local Q = sns(); on(Q)
    Q.OnEvent("DUEL_REQUESTED", "Rando-Realm")
    eq(log(), "CancelDuel,Hide:DUEL_REQUESTED")
end
function T.test_stranger_invite_declined()
    local Q = sns(); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Rando-Realm", false, false, false, true, false, "Player-1-AAA")
    eq(log(), "DeclineGroup,Hide:PARTY_INVITE")
end
function T.test_off_by_default()
    local Q = sns()
    Q.OnEvent("DUEL_REQUESTED", "Rando"); Q.OnEvent("PARTY_INVITE_REQUEST", "Rando", false, false, false, true, false, "Player-1-A")
    eq(log(), "", "opt-in: nothing without the setting")
    eq(Q.Get("strangerDuel"), false); eq(Q.Get("strangerInvite"), false); eq(Q.Get("questShare"), false)
end
function T.test_guild_invite_passes()
    local Q = sns({ guild = { Bob = true } }); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Bob-Realm", false, false, false, true, false, "Player-1-B"); eq(log(), "")
    Q.OnEvent("DUEL_REQUESTED", "Bob"); eq(log(), "")
end
function T.test_friend_and_bnet_pass()
    local Q = sns({ friends = { ["Player-1-F"] = true }, bnet = { ["Player-1-N"] = true } }); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Fay", false, false, false, true, false, "Player-1-F")
    Q.OnEvent("PARTY_INVITE_REQUEST", "Nat", false, false, false, true, false, "Player-1-N")
    eq(log(), "")
end
function T.test_finder_invite_with_roles_passes()
    local Q = sns(); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Lead", false, true, false, true, false, "Player-1-L"); eq(log(), "", "healer role proposed")
    Q.OnEvent("PARTY_INVITE_REQUEST", "Lead", true, false, false, true, false, "Player-1-L"); eq(log(), "", "tank role proposed")
    Q.OnEvent("PARTY_INVITE_REQUEST", "Lead", false, false, true, true, false, "Player-1-L"); eq(log(), "", "damage role proposed")
end
function T.test_referral_probe_gets_guid_and_unrelated_booleans_ignored()
    local Q = sns({ referral = true }); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Lead", false, false, false, true, false, "Player-1-L"); eq(log(), "", "referral says quick join")
    eq(W.refArgs[1], "Player-1-L", "probe is given the guid")
    W.calls = {}
    Q.OnEvent("PARTY_INVITE_REQUEST", "Rando", false, false, false, true, false); eq(log(), "DeclineGroup,Hide:PARTY_INVITE", "no guid: name-only, no probe")
    eq(W.refArgs[2], nil)
end
function T.test_guid_found_by_prefix_not_position()
    local Q = sns({ friends = { ["Player-1-F"] = true } }); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Fay", false, false, false, true, false, "Player-1-F", false); eq(log(), "", "retail position")
    Q.OnEvent("PARTY_INVITE_REQUEST", "Fay", "Player-1-F"); eq(log(), "", "found wherever it sits")
end
function T.test_name_only_invite_falls_back()
    local Q = sns({ guild = { Bob = true } }); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Bob-Realm", false, false, false, true, false); eq(log(), "")
    Q.OnEvent("PARTY_INVITE_REQUEST", "Rando", false, false, false, true, false); eq(log(), "DeclineGroup,Hide:PARTY_INVITE")
end
function T.test_duel_tip_makes_no_battlenet_claim()
    local Q = sns()
    assert(Q.DUEL_TIP and not Q.DUEL_TIP:lower():find("battle"), "duels carry only a name, so no Battle.net exemption is claimed")
end
function T.test_quest_share_sender_with_realm()
    local Q = sns({ party = { Pat = true } }); on(Q)
    Q.OnEvent("QUEST_ACCEPT_CONFIRM", "Pat-Realm", "Wolves"); eq(log(), "ConfirmAcceptQuest")
end
function T.test_secret_inviter_left_alone()
    local Q = sns(); on(Q)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Rando", false, false, false, true, false, "SECRET"); eq(log(), "")
    Q.OnEvent("DUEL_REQUESTED", "SECRET"); eq(log(), "")
end
function T.test_missing_apis_tolerated()
    local Q = sns({ noDecline = true, noCancel = true }); on(Q)
    Q.OnEvent("DUEL_REQUESTED", "Rando"); Q.OnEvent("PARTY_INVITE_REQUEST", "Rando", false, false, false, true, false, "Player-1-A")
    eq(log(), "", "nothing called, no error, popup left to the player")
end
function T.test_gamepad_stands_down()
    local Q = sns({ pad = true }); on(Q)
    Q.OnEvent("DUEL_REQUESTED", "Rando"); eq(log(), "")
end
function T.test_separate_switches()
    local Q = sns(); Q.Set("strangerDuel", true)
    Q.OnEvent("PARTY_INVITE_REQUEST", "Rando", false, false, false, true, false, "Player-1-A"); eq(log(), "")
    Q.OnEvent("DUEL_REQUESTED", "Rando"); eq(log(), "CancelDuel,Hide:DUEL_REQUESTED")
end
function T.test_quest_share_party_only()
    local Q = sns({ party = { Pat = true } }); on(Q)
    Q.OnEvent("QUEST_ACCEPT_CONFIRM", "Pat", "Wolves"); eq(log(), "ConfirmAcceptQuest")
    W.calls = {}
    Q.OnEvent("QUEST_ACCEPT_CONFIRM", "Rando", "Wolves"); eq(log(), "", "a stranger's share is not accepted")
    Q.Set("questShare", false); Q.OnEvent("QUEST_ACCEPT_CONFIRM", "Pat", "Wolves"); eq(log(), "", "off")
    Q.Set("questShare", true); W.combat = true
    Q.OnEvent("QUEST_ACCEPT_CONFIRM", "Pat", "Wolves"); eq(log(), "", "never in combat")
end
function T.test_john_tools()
    local Q, ns = sns()
    local TL = ns.Tools
    assert(TL.reg["qol.stranger_block"] and TL.reg["qol.stranger_block"].kind == "action")
    assert(TL.reg["qol.stranger_status"] and TL.reg["qol.stranger_status"].kind == "read")
    TL.reg["qol.stranger_block"].run({ duels = true, invites = false, quests = true })
    eq(Q.Get("strangerDuel"), true); eq(Q.Get("strangerInvite"), false); eq(Q.Get("questShare"), true)
    eq(TL.reg["qol.stranger_status"].run({}).duels, true)
end
return T
