-- 4.20 F272 quest automation (QoL.lua): accept / hand in / per-class reward picks / share / skip grey / Shift modifier; never in
-- combat. Saved picks + Take button on the reward panel (Overlay.lua). Spec naowh-questing-automation.md 4.1-4.5.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local W
local function link(id) return "|cff1eff00|Hitem:" .. id .. "::::::::20|h[Item " .. id .. "]|h|r" end
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.C_Item = nil
    W = { calls = {}, combat = false, shift = false, class = o.class or "WARRIOR", choices = {}, money = 0, group = false, out = {} }
    local function rec(name) return function(...) W.calls[#W.calls + 1] = name .. "(" .. table.concat({ tostring((...)) }, ",") .. ")" end end
    _G.InCombatLockdown = function() return W.combat end
    _G.IsShiftKeyDown = function() return W.shift end
    _G.print = function(x) W.out[#W.out + 1] = tostring(x) end
    _G.UnitClass = function() return "Class", W.class end
    _G.UnitIsPlayer = function(u) return u == "questnpc" and W.fromPlayer or false end
    _G.IsInGroup = function() return W.group end
    _G.C_GossipInfo = {
        GetActiveQuests = function() return W.active or {} end, GetAvailableQuests = function() return W.available or {} end,
        SelectActiveQuest = rec("SelectActiveQuest"), SelectAvailableQuest = rec("SelectAvailableQuest"),
    }
    _G.GetNumActiveQuests = function() return #(W.gActive or {}) end
    _G.GetActiveTitle = function(i) return "t", W.gActive[i].done end
    _G.GetActiveQuestID = function(i) return W.gActive[i].id end
    _G.GetNumAvailableQuests = function() return #(W.gAvail or {}) end
    _G.GetAvailableQuestInfo = function(i) local q = W.gAvail[i]; return q.grey, 0, false, false, q.id end
    _G.SelectActiveQuest, _G.SelectAvailableQuest = rec("SelectActiveQuest#"), rec("SelectAvailableQuest#")
    _G.C_QuestLog = { IsQuestTrivial = function(id) return W.grey == id end, IsPushableQuest = function(id) return W.pushable ~= false end,
        SetSelectedQuest = rec("SetSelectedQuest") }
    _G.QuestLogPushQuest = rec("QuestLogPushQuest")
    _G.GetQuestID = function() return W.quest end
    _G.AcceptQuest, _G.CompleteQuest, _G.GetQuestReward = rec("AcceptQuest"), rec("CompleteQuest"), rec("GetQuestReward")
    _G.IsQuestCompletable = function() return W.completable end
    _G.GetQuestMoneyToGet = function() return W.money end
    _G.GetNumQuestChoices = function() return #W.choices end
    _G.GetQuestItemLink = function(kind, i) return kind == "choice" and W.choices[i] and link(W.choices[i]) or nil end
    _G.TorporSimGuildData = { favor = { writs = { { id = 1, q = 900 } }, sealed = {} } }
    _G.C_AddOns = nil
    _G.TorporSimDB, _G.TorporSimCharDB = o.db, nil
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "GuildData", "Favor", "Tools", "QoL")
    _G.CreateFrame = cf
    ns.GD = ns.GD or {}
    ns.GD.Data = function() return _G.TorporSimGuildData end
    return ns.QoL, ns
end
local function on(Q, ...) for k, v in pairs({ ... }) do Q.Set(v, true) end end
local function calls() local s = table.concat(W.calls, ","); W.calls = {}; return s end

function T.test_all_off_by_default()
    local Q = setup()
    W.available, W.quest, W.completable = { { questID = 5 } }, 5, true
    Q.OnEvent("GOSSIP_SHOW"); Q.OnEvent("QUEST_DETAIL"); Q.OnEvent("QUEST_PROGRESS"); Q.OnEvent("QUEST_COMPLETE")
    eq(calls(), "")
end

function T.test_hand_in_first_finished_before_opening_available()
    local Q = setup(); on(Q, "questAccept", "questTurnIn")
    W.active, W.available = { { questID = 3, isComplete = false }, { questID = 4, isComplete = true } }, { { questID = 7 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "SelectActiveQuest(4)")
    W.active = { { questID = 3, isComplete = false } }
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "SelectAvailableQuest(7)")
    W.gActive, W.gAvail = { { id = 3, done = false }, { id = 4, done = true } }, { { id = 7 } }
    Q.OnEvent("QUEST_GREETING"); eq(calls(), "SelectActiveQuest#(2)", "the old greeting frame goes by index")
end

function T.test_turn_in_only_when_hand_in_on_and_accept_only_when_accept_on()
    local Q = setup(); on(Q, "questAccept")
    W.active, W.available = { { questID = 4, isComplete = true } }, { { questID = 7 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "SelectAvailableQuest(7)", "hand in off: the finished quest is left")
    Q.Set("questAccept", false); Q.Set("questTurnIn", true)
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "SelectActiveQuest(4)")
    W.active = {}; Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "", "accept off: the new quest is left")
end

function T.test_skip_grey_opens_first_non_grey()
    local Q = setup(); on(Q, "questAccept", "questSkipGrey")
    W.available = { { questID = 6, isTrivial = true }, { questID = 7 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "SelectAvailableQuest(7)")
    W.available = { { questID = 6, isTrivial = true } }
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "", "only grey: nothing")
    W.gAvail = { { id = 6, grey = true }, { id = 8 } }
    Q.OnEvent("QUEST_GREETING"); eq(calls(), "SelectAvailableQuest#(2)")
    W.quest, W.grey = 6, 6
    Q.OnEvent("QUEST_DETAIL"); eq(calls(), "", "grey quest text left open")
    Q.Set("questSkipGrey", false); Q.OnEvent("QUEST_DETAIL"); eq(calls(), "AcceptQuest(nil)", "skip grey off: grey accepted")
end

function T.test_modifier_suspends_and_trigger_mode_inverts()
    local Q = setup(); on(Q, "questAccept")
    W.quest = 7
    W.shift = true; Q.OnEvent("QUEST_DETAIL"); eq(calls(), "", "Shift suspends")
    Q.Set("questMod", "trigger")
    Q.OnEvent("QUEST_DETAIL"); eq(calls(), "AcceptQuest(nil)", "trigger: Shift runs it")
    W.shift = false; Q.OnEvent("QUEST_DETAIL"); eq(calls(), "", "trigger: without Shift nothing")
end

function T.test_never_in_combat()
    local Q = setup(); on(Q, "questAccept", "questTurnIn")
    W.combat, W.available, W.quest, W.completable, W.choices = true, { { questID = 7 } }, 7, true, {}
    Q.OnEvent("GOSSIP_SHOW"); Q.OnEvent("QUEST_DETAIL"); Q.OnEvent("QUEST_PROGRESS"); Q.OnEvent("QUEST_COMPLETE")
    eq(calls(), "")
end

function T.test_progress_and_reward_without_choice()
    local Q = setup(); on(Q, "questTurnIn")
    W.quest, W.completable = 7, false
    Q.OnEvent("QUEST_PROGRESS"); eq(calls(), "", "not completable yet")
    W.completable = true; Q.OnEvent("QUEST_PROGRESS"); eq(calls(), "CompleteQuest(nil)")
    Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "GetQuestReward(0)", "no choice")
    W.choices = { 501 }; Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "GetQuestReward(1)", "one choice is no choice")
    W.choices = { 501, 502 }; Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "", "a real choice waits for the player")
end

function T.test_gold_cost_quest_left_at_reward()
    local Q = setup(); on(Q, "questTurnIn")
    W.quest, W.money = 7, 500
    Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "", "Blizzard's gold confirmation is never skipped")
end

function T.test_saved_pick_selected_only_for_own_class()
    local Q = setup(); on(Q, "questTurnIn")
    W.quest, W.choices = 7, { 501, 502, 503 }
    eq(Q.SavePick(7, 502), true)
    eq(Q.Pick(7), 502)
    Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "GetQuestReward(2)")
    W.choices = { 501, 503 }; Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "", "pick not among the choices: wait")
    W.class, W.choices = "MAGE", { 501, 502, 503 }
    eq(Q.Pick(7), nil, "a Warrior pick is not the Mage's")
    Q.OnEvent("QUEST_COMPLETE"); eq(calls(), "")
    eq(_G.TorporSimDB.questPicks.WARRIOR[7], 502, "per class, account-wide")
    W.class = "WARRIOR"; eq(Q.ClearPicks(), 1); eq(Q.Pick(7), nil)
end

function T.test_share_after_accept_in_party_out_of_combat()
    local Q = setup(); on(Q, "questAccept", "questShare")
    W.quest, W.group = 7, true
    Q.OnEvent("QUEST_DETAIL"); calls()
    Q.OnEvent("QUEST_ACCEPTED", 7); eq(calls(), "SetSelectedQuest(7),QuestLogPushQuest(nil)")
    Q.OnEvent("QUEST_ACCEPTED", 7); eq(calls(), "", "shared once")
    W.group = false; Q.OnEvent("QUEST_ACCEPTED", 8); eq(calls(), "", "solo: nothing to share")
    W.group, W.pushable = true, false; Q.OnEvent("QUEST_ACCEPTED", 9); eq(calls(), "", "not pushable")
end

function T.test_share_skipped_in_combat()
    local Q = setup(); on(Q, "questShare")
    W.group, W.combat = true, true
    Q.OnEvent("QUEST_ACCEPTED", 7); eq(calls(), "")
    W.combat = false; Q.OnEvent("PLAYER_REGEN_ENABLED"); eq(calls(), "", "skipped, not queued")
end

function T.test_shared_quest_not_reshared()
    local Q = setup(); on(Q, "questAccept", "questShare")
    W.quest, W.group, W.fromPlayer = 7, true, true
    Q.OnEvent("QUEST_DETAIL"); eq(calls(), "AcceptQuest(nil)")
    Q.OnEvent("QUEST_ACCEPTED", 7); eq(calls(), "", "someone shared it with us")
end

function T.test_writs_still_handled_when_quest_automation_on()
    local Q = setup(); on(Q, "writAuto", "questAccept")
    W.available = { { questID = 5 }, { questID = 900 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(calls(), "SelectAvailableQuest(900)", "one select per event: the writ")
end

function T.test_john_tools()
    local Q, ns = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "quest.automation", "quest.set_automation", "quest.picks", "quest.clear_picks" }) do assert(TL.reg[n], n) end
    eq(TL.reg["quest.set_automation"].kind, "action")
    TL.reg["quest.set_automation"].run({ what = "hand_in", on = true })
    eq(Q.Get("questTurnIn"), true)
    eq(TL.reg["quest.automation"].run({}).hand_in, true)
    Q.SavePick(7, 502)
    eq(TL.reg["quest.picks"].run({})[7], 502)
    TL.reg["quest.clear_picks"].run({}); eq(Q.Pick(7), nil)
end

return T
