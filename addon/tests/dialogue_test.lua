-- F328: Dialogue.lua replaces GossipFrame and QuestFrame visually (swap helper F306, mode cover: alpha 0 + our shield, never Hide()).
-- Quest and gossip text in one pane; number keys pick options (out of combat, no modifier); accept / continue / complete buttons;
-- a reward choice is never taken for the player; "Blizzard's window" switch; John tools are settings only (never an option pick).
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local T = {}
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local calls, st, prop
local function setup(o)
    o = o or {}
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB = o.db or {}
    _G.print = function() end
    calls = {}
    st = { gossip = { text = "Greetings, traveller.", options = { { gossipOptionID = 11, name = "I want to browse your wares." }, { gossipOptionID = 12, name = "Train me." } },
        avail = { { questID = 501, title = "Wolves at the Gate" } }, active = { { questID = 502, title = "Pelts", isComplete = true } } },
        quest = { title = "Wolves at the Gate", text = "They keep coming.", objective = "Slay 8 wolves.", progress = "Is it done?", reward = "Well met.",
            completable = true, choices = {}, money = 1250, xp = 300 } }
    local function rec(n, ret) return function(...) calls[#calls + 1] = { n, ... }; return ret end end
    _G.C_GossipInfo = { GetText = function() return st.gossip.text end, GetOptions = function() return st.gossip.options end,
        GetAvailableQuests = function() return st.gossip.avail end, GetActiveQuests = function() return st.gossip.active end,
        SelectOption = rec("SelectOption"), SelectAvailableQuest = rec("SelectAvailableQuest"), SelectActiveQuest = rec("SelectActiveQuest"),
        CloseGossip = rec("CloseGossip") }
    _G.GetTitleText = function() return st.quest.title end
    _G.GetQuestText = function() return st.quest.text end
    _G.GetObjectiveText = function() return st.quest.objective end
    _G.GetProgressText = function() return st.quest.progress end
    _G.GetRewardText = function() return st.quest.reward end
    _G.IsQuestCompletable = function() return st.quest.completable end
    _G.GetNumQuestChoices = function() return #st.quest.choices end
    _G.GetQuestItemInfo = function(kind, i) local c = st.quest.choices[i]; if kind == "choice" and c then return c.name, c.tex, 1, c.q or 1, true end end
    _G.GetQuestItemLink = function(kind, i) local c = st.quest.choices[i]; return c and ("|cffffffff|Hitem:" .. c.id .. "::::::::|h[" .. c.name .. "]|h|r") end
    _G.GetNumQuestRewards = function() return 0 end
    _G.GetRewardMoney = function() return st.quest.money end
    _G.GetRewardXP = function() return st.quest.xp end
    _G.AcceptQuest = rec("AcceptQuest"); _G.DeclineQuest = rec("DeclineQuest"); _G.CompleteQuest = rec("CompleteQuest")
    _G.GetQuestReward = rec("GetQuestReward"); _G.CloseQuest = rec("CloseQuest")
    _G.GetNumActiveQuests = function() return 0 end; _G.GetNumAvailableQuests = function() return 0 end
    _G.GetGreetingText = function() return "" end
    for _, n in ipairs({ "GossipFrame", "QuestFrame" }) do
        local f = W.CreateFrame("Frame", n, _G.UIParent); f:SetSize(340, 440); f:SetPoint("TOPLEFT", 20, -100); f:Hide()
        f:RegisterEvent("GOSSIP_SHOW")
    end
    local ns = Mock.load("Json", "Secrets", "Swap", "Tools", "Dialogue")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    prop = nil
    return ns, ns.Dialogue, function() return prop end
end
local function key(k, mods)
    local win = _G.TorporSimDialogue
    win.SetPropagateKeyboardInput = function(_, v) prop = v end
    _G.IsShiftKeyDown = function() return mods and mods.shift or false end
    _G.IsControlKeyDown = function() return mods and mods.ctrl or false end
    _G.IsAltKeyDown = function() return mods and mods.alt or false end
    if not (mods and mods.fast) then W.Advance(0.5) end -- the auto-repeat guard ignores the same key inside ~0.3 s
    W.Run(win, "OnKeyDown", k)
end
local function last(n) for i = #calls, 1, -1 do if calls[i][1] == n then return calls[i] end end end
local function openGossip() W.Fire("GOSSIP_SHOW"); _G.GossipFrame:Show() end
local function openQuest(ev) W.Fire(ev); _G.QuestFrame:Show() end

function T.test_no_hide_no_replace_and_covered()
    local src = assert(io.open(Mock.addon_dir .. "/Dialogue.lua")):read("*a")
    assert(not src:find("GossipFrame:Hide", 1, true) and not src:find("QuestFrame:Hide", 1, true), "never Hide() theirs")
    assert(not src:find("UISpecialFrames", 1, true) and not src:find("UnregisterAllEvents", 1, true))
    assert(not src:find("%%d"), "no %d")
    local ns = setup()
    assert(ns.Swap.regs.dialogue_gossip and ns.Swap.regs.dialogue_quest, "both registered with the swap helper")
    eq(ns.Swap.regs.dialogue_gossip.mode, "cover", "cover mode")
    openGossip()
    eq(_G.GossipFrame:GetAlpha(), 0, "theirs faded"); eq(_G.GossipFrame:IsShown(), true, "never hidden")
    eq(_G.TorporSimDialogue:IsShown(), true, "ours up")
    clean()
end

function T.test_gossip_rows_order_and_number_keys()
    local _, D = setup()
    openGossip()
    local m = D.Model("gossip")
    eq(m.body, "Greetings, traveller.")
    eq(#m.rows, 4); eq(m.rows[1].key, 1)
    eq(m.rows[1].label, "Pelts", "finished quest first"); eq(m.rows[2].label, "Wolves at the Gate", "then available"); eq(m.rows[3].label, "I want to browse your wares.")
    key("2"); eq(last("SelectAvailableQuest")[2], 501, "key 2 -> available quest")
    key("1"); eq(last("SelectActiveQuest")[2], 502)
    key("4"); eq(last("SelectOption")[2], 12)
    clean()
end

function T.test_keys_off_in_combat_with_modifier_and_unhandled_pass()
    local _, _, prop = setup()
    openGossip()
    key("1", { shift = true }); eq(#calls, 0, "shift: not ours"); eq(prop(), true, "propagated")
    key("9"); eq(#calls, 0, "beyond the rows"); eq(prop(), true)
    key("F"); eq(#calls, 0); eq(prop(), true)
    key("3"); eq(#calls, 1); eq(prop(), false, "a handled key is eaten")
    Mock.combat = true; W.S.combat = true
    key("3"); eq(#calls, 1, "no pick in combat")
    clean()
end

function T.test_quest_detail_accept_decline()
    local _, D = setup()
    openQuest("QUEST_DETAIL")
    local m = D.Model("detail")
    eq(m.title, "Wolves at the Gate"); assert(m.body:find("They keep coming.", 1, true) and m.body:find("Slay 8 wolves.", 1, true), "text + objective")
    eq(m.primary.label, "Accept")
    key("1"); eq(#calls, 1); eq(calls[1][1], "AcceptQuest")
    key("2"); eq(last("DeclineQuest") ~= nil, true, "key 2 declines")
    clean()
end

function T.test_progress_not_completable_does_nothing()
    local _, D = setup()
    st.quest.completable = false
    openQuest("QUEST_PROGRESS")
    local m = D.Model("progress")
    eq(m.primary.label, "Continue"); eq(m.primary.disabled, true)
    key("1"); eq(last("CompleteQuest"), nil)
    st.quest.completable = true
    W.Fire("QUEST_PROGRESS"); key("1"); eq(last("CompleteQuest") ~= nil, true)
    clean()
end

function T.test_reward_choice_never_taken_for_the_player()
    local _, D = setup()
    st.quest.choices = { { name = "Sword", tex = 1, id = 1001, q = 3 }, { name = "Staff", tex = 2, id = 1002, q = 2 } }
    openQuest("QUEST_COMPLETE")
    local m = D.Model("complete")
    eq(#m.rows, 2, "two choices as rows"); eq(m.primary.label, "Complete"); eq(m.primary.disabled, true, "needs a pick")
    key("0"); eq(last("GetQuestReward"), nil, "no reward before a pick")
    key("2"); eq(last("GetQuestReward"), nil, "a number key only picks")
    key("0"); eq(last("GetQuestReward")[2], 2, "then complete takes the picked choice")
    clean()
end

function T.test_single_or_no_choice_completes_with_key_1()
    local _, D = setup()
    openQuest("QUEST_COMPLETE")
    eq(D.Model("complete").primary.disabled, false)
    key("1"); eq(last("GetQuestReward")[2], 0)
    clean()
end

function T.test_gold_cost_quest_not_completed_blindly_is_still_a_click()
    -- completing is always the player's own key press or click; the module never completes from an event
    local _, D = setup()
    openQuest("QUEST_COMPLETE"); W.Fire("QUEST_COMPLETE")
    eq(last("GetQuestReward"), nil)
    clean()
end

function T.test_toggle_back_to_blizzard_without_closing_the_dialogue()
    local ns = setup()
    openGossip()
    local sw = _G.TorporSimDialogue.switch
    assert(sw, "switch button"); sw:Click()
    eq(_G.GossipFrame:GetAlpha(), 1, "theirs back"); eq(_G.TorporSimDialogue:IsShown(), false, "ours closed")
    eq(last("CloseGossip"), nil, "the NPC conversation stays open")
    eq(_G.GossipFrame:IsShown(), true)
    clean()
end

function T.test_our_close_ends_the_conversation()
    setup()
    openGossip()
    _G.TorporSimDialogue.close:Click()
    eq(last("CloseGossip") ~= nil, true); eq(_G.GossipFrame:GetAlpha(), 1, "theirs restored for next time")
    clean()
end

function T.test_setting_use_blizzard_keeps_ours_shut()
    local ns, D = setup()
    D.SetUseBlizzard(true)
    openGossip(); openQuest("QUEST_DETAIL")
    eq(D.IsShown(), false); eq(_G.GossipFrame:GetAlpha(), 1)
    D.SetUseBlizzard(false)
    clean()
end

function T.test_events_close_ours()
    setup()
    openGossip(); W.Fire("GOSSIP_CLOSED")
    eq(_G.TorporSimDialogue:IsShown(), false)
    clean()
end

function T.test_john_tools_settings_only()
    local ns = setup()
    local R = ns.Tools
    local r = R.Call("dialogue.status")
    assert(r.ok and type(r.r) == "table" and r.r.on ~= nil, "status")
    for _, n in ipairs({ "dialogue.status", "dialogue.set_on", "dialogue.set_keys" }) do assert(R.reg[n], n .. " registered") end
    for _, d in ipairs(R.List()) do
        if d.name:find("^dialogue%.") then assert(not d.name:find("pick") and not d.name:find("accept") and not d.name:find("complete"), d.name) end
    end
    eq(R.Call("dialogue.set_on", { on = false }).ok, true)
    eq(ns.Dialogue.On(), false)
    eq(R.Call("dialogue.set_keys", { on = false }).ok, true)
    eq(ns.Dialogue.Keys(), false)
    clean()
end

-- ---- fresh review round (4 Important + minors)
local function two() st.quest.choices = { { name = "Sword", tex = 1, id = 1001, q = 3 }, { name = "Staff", tex = 2, id = 1002, q = 2 } } end

function T.test_stale_reward_pick_never_carries_over()
    local _, D = setup()
    two(); openQuest("QUEST_COMPLETE")
    key("2"); eq(D.picked, 2, "picked")
    W.Fire("QUEST_FINISHED"); eq(D.picked, nil, "close resets the pick"); eq(D.kind, nil, "and the kind")
    _G.QuestFrame:Hide()
    openQuest("QUEST_COMPLETE")
    local m = D.Model("complete")
    eq(m.rows[1].picked, false, "nothing pre-marked"); eq(m.rows[2].picked, false); eq(m.primary.disabled, true)
    key("0"); eq(last("GetQuestReward"), nil, "no reward without a fresh pick")
    -- a new QUEST_COMPLETE while the pane stays up also clears it
    key("1"); eq(D.picked, 1); W.Fire("QUEST_COMPLETE"); eq(D.picked, nil, "QUEST_COMPLETE resets")
    key("2"); W.Fire("QUEST_DETAIL"); eq(D.picked, nil, "QUEST_DETAIL resets")
    -- a pick beyond the number of choices is never sent
    W.Fire("QUEST_COMPLETE"); D.picked = 5; D.Refresh(); key("0"); eq(last("GetQuestReward"), nil, "pick > choices")
    clean()
end

function T.test_propagate_restored_after_handled_key_and_in_combat()
    local _, D, prop = setup()
    openGossip()
    key("3"); eq(prop(), false, "eaten for the consumed key"); W.Advance(0.05); eq(prop(), true, "restored a frame later")
    key("3"); eq(prop(), false); W.Fire("PLAYER_REGEN_DISABLED"); eq(prop(), true, "combat start restores")
    Mock.combat = true; W.S.combat = true
    openGossip(); key("F"); eq(prop(), true, "never false in combat")
    calls = {}; key("3"); eq(prop(), true, "a number key in combat is not ours and passes"); eq(#calls, 0)
    clean()
end

function T.test_greeting_switch_button_uses_the_active_registration()
    local ns, D = setup()
    _G.GetGreetingText = function() return "Hail." end
    _G.GetNumAvailableQuests = function() return 1 end; _G.GetAvailableTitle = function() return "Wolves" end
    openQuest("QUEST_GREETING")
    eq(D.kind, "greeting"); eq(_G.TorporSimDialogue:IsShown(), true); eq(_G.QuestFrame:GetAlpha(), 0, "QuestFrame covered")
    _G.TorporSimDialogue.switch:Click()
    eq(_G.QuestFrame:GetAlpha(), 1, "the quest registration switched"); eq(_G.TorporSimDialogue:IsShown(), false)
    clean()
end

function T.test_close_only_closes_its_own_kind()
    local _, D = setup()
    openGossip(); W.Fire("QUEST_DETAIL")
    eq(D.kind, "detail"); W.Fire("GOSSIP_CLOSED"); eq(D.IsShown(), true, "GOSSIP_CLOSED leaves the quest pane")
    _G.GossipFrame:Hide(); eq(D.IsShown(), true, "GossipFrame OnHide leaves the quest pane")
    eq(last("CloseGossip"), nil)
    W.Fire("QUEST_FINISHED"); eq(D.IsShown(), false, "QUEST_FINISHED closes quest kinds")
    openGossip(); W.Fire("QUEST_FINISHED"); eq(D.IsShown(), true, "QUEST_FINISHED leaves gossip")
    W.Fire("GOSSIP_CLOSED"); eq(D.IsShown(), false)
    eq(D.Close("nonsense"), nil)
    clean()
end

function T.test_kind_derived_from_the_api_not_stale_events()
    local _, D = setup()
    W.Fire("QUEST_COMPLETE") -- pane not shown: only a hint remains
    st.quest.reward = ""; st.quest.progress = ""
    _G.QuestFrame:Show()
    eq(D.kind, "detail", "stale complete hint ignored")
    W.Fire("QUEST_FINISHED"); eq(D.kind, nil, "kind reset in Close")
    eq(D.questKind, nil, "event hint reset")
    clean()
end

function T.test_buttons_check_combat_and_combat_start_restores_blizzard()
    local _, D = setup()
    openQuest("QUEST_DETAIL")
    Mock.combat = true; W.S.combat = true
    _G.TorporSimDialogue.primary:Click(); _G.TorporSimDialogue.secondary:Click()
    eq(#calls, 0, "buttons are inert in combat")
    Mock.combat = false; W.S.combat = false
    W.Fire("PLAYER_REGEN_DISABLED")
    eq(D.IsShown(), false, "pane closed on combat start"); eq(_G.QuestFrame:GetAlpha(), 1, "Blizzard's window restored")
    eq(last("CloseQuest"), nil, "the conversation stays open")
    clean()
end

function T.test_key_auto_repeat_ignored()
    local _, D = setup()
    openGossip()
    key("3", { fast = true }); key("3", { fast = true }); key("3", { fast = true })
    local n = 0; for _, c in ipairs(calls) do if c[1] == "SelectOption" then n = n + 1 end end
    eq(n, 1, "held key acts once")
    key("3"); n = 0; for _, c in ipairs(calls) do if c[1] == "SelectOption" then n = n + 1 end end
    eq(n, 2, "a later press acts again")
    clean()
end

function T.test_secret_values_read_as_absent_and_item_updates_refresh()
    local _, D = setup()
    local S = Mock.SECRET
    st.gossip.active = { { questID = 502, title = "Pelts", isComplete = S } }
    openGossip()
    for _, r in ipairs(D.Model("gossip").rows) do if r.label == "Pelts" then eq(r.sub, "In progress", "secret isComplete not complete") end end
    two(); st.quest.choices[1].tex = S
    _G.GetQuestItemLink = function() return S end
    openQuest("QUEST_COMPLETE")
    eq(D.Model("complete").rows[1].icon, nil, "secret texture absent")
    st.quest.choices[2].name = "Staff of Awe"; W.Fire("QUEST_ITEM_UPDATE")
    eq(D.model.rows[2].label, "Staff of Awe", "QUEST_ITEM_UPDATE refreshes")
    clean()
end

return T
