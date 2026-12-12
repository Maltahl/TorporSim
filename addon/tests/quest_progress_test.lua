-- 4.20 F274: party quest progress lines + quest levels in chat (QoL.lua, spec naowh-questing-automation.md 4.12, 4.13). Off by default.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local sent, W
local NAMES = { [1] = "ERR_QUEST_ADD_KILL_SII", [2] = "ERR_QUEST_OBJECTIVE_COMPLETE_S", [3] = "ERR_QUEST_OBJECTIVE_COMPLETE", [4] = "ERR_OTHER" }
local function qp(o)
    o = o or {}
    Mock.reset()
    sent = {}
    W = { party = o.party ~= false, raid = o.raid, lock = o.lock }
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    _G.LE_PARTY_CATEGORY_HOME = 1
    _G.GetTime = function() return W.now or 100 end
    _G.IsInGroup = function(cat)
        if cat == nil then return W.party or W.inst end
        if cat == 1 then return W.party end
        return W.inst
    end
    _G.IsInRaid = function() return W.raid and true or false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return W.lock and true or false end }
    _G.GetGameMessageInfo = function(t) return NAMES[t] end
    _G.SendChatMessage = function(m, ch) sent[#sent + 1] = { m, ch } end
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "Tools", "QoL")
    _G.CreateFrame = cf
    return ns.QoL, ns
end

function T.test_progress_off_by_default()
    local Q = qp()
    eq(Q.Get("questProgress"), false); eq(Q.Get("questLevels"), false)
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 1/8")
    eq(#sent, 0)
end
function T.test_progress_announce_party_only_not_in_lockdown()
    local Q = qp(); Q.Set("questProgress", true)
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 1/8")
    eq(#sent, 1); eq(sent[1][1], "Boar slain: 1/8"); eq(sent[1][2], "PARTY")
    Q.OnEvent("UI_INFO_MESSAGE", 4, "Something else")
    eq(#sent, 1, "other message types ignored")
    W.raid = true; Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 2/8"); eq(#sent, 1, "never in a raid")
    W.raid, W.lock = nil, true; Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 2/8"); eq(#sent, 1, "never in chat lockdown")
    W.lock, W.party = nil, false; Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 2/8"); eq(#sent, 1, "not alone")
end
function T.test_progress_instance_group_skipped()
    local Q = qp({ party = false }); Q.Set("questProgress", true)
    W.inst = true
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 1/8")
    eq(#sent, 0, "instance-only group: PARTY is the wrong channel")
    W.party = true
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 2/8")
    eq(#sent, 1, "home party still works")
end
function T.test_progress_dedupe_same_text()
    local Q = qp(); Q.Set("questProgress", true)
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 1/8")
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 1/8")
    eq(#sent, 1, "same text within 1s sent once")
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 2/8")
    eq(#sent, 2, "different text passes")
    W.now = 102; Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 2/8")
    eq(#sent, 3, "same text after the window passes")
end
function T.test_progress_secret_payload_dropped()
    local Q = qp(); Q.Set("questProgress", true)
    Q.OnEvent("UI_INFO_MESSAGE", Mock.SECRET, "Boar slain: 1/8")
    Q.OnEvent("UI_INFO_MESSAGE", 1, Mock.SECRET)
    eq(#sent, 0)
end
function T.test_progress_only_finished()
    local Q = qp(); Q.Set("questProgress", true); Q.Set("questProgressDone", true)
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 3/8"); eq(#sent, 0)
    Q.OnEvent("UI_INFO_MESSAGE", 1, "Boar slain: 8/8"); eq(#sent, 1)
    Q.OnEvent("UI_INFO_MESSAGE", 2, "Boar slain (Complete)"); eq(#sent, 2, "a named complete line counts")
    Q.OnEvent("UI_INFO_MESSAGE", 3, "Objective Complete."); eq(#sent, 2, "the nameless line is skipped")
end
function T.test_quest_link_level_added_once()
    local Q = qp(); Q.Set("questLevels", true)
    local hide, m = Q.QuestLevelFilter(nil, "CHAT_MSG_PARTY", "see |cffffff00|Hquest:123:12|h[Wolves]|h|r ok")
    eq(hide, false); eq(m, "see |cffffff00|Hquest:123:12|h[[12] Wolves]|h|r ok")
    local _, m2 = Q.QuestLevelFilter(nil, "CHAT_MSG_PARTY", m); eq(m2, nil, "already has a level")
    local _, m3 = Q.QuestLevelFilter(nil, "CHAT_MSG_PARTY", "|Hquest:5:-1|h[Scaled]|h"); eq(m3, nil, "scaling level left alone")
    local _, m4 = Q.QuestLevelFilter(nil, "CHAT_MSG_PARTY", "|Hquest:5:0|h[Zero]|h"); eq(m4, nil)
    Q.Set("questLevels", false)
    local _, m5 = Q.QuestLevelFilter(nil, "CHAT_MSG_PARTY", "|Hquest:5:9|h[Off]|h"); eq(m5, nil, "off")
    Q.Set("questLevels", true)
    local h6, m6 = Q.QuestLevelFilter(nil, "CHAT_MSG_PARTY", Mock.SECRET); eq(h6, false); eq(m6, nil, "secret text skipped")
end
function T.test_tools_registered()
    local Q, ns = qp()
    local TL = ns.Tools
    assert(TL.reg["quest.set_progress_lines"] and TL.reg["quest.set_progress_lines"].kind == "action")
    assert(TL.reg["quest.set_levels_in_chat"] and TL.reg["quest.set_levels_in_chat"].kind == "action")
    TL.reg["quest.set_progress_lines"].run({ on = true }); eq(Q.Get("questProgress"), true)
    TL.reg["quest.set_levels_in_chat"].run({ on = true }); eq(Q.Get("questLevels"), true)
    TL.reg["quest.set_levels_in_chat"].run({ on = false }); eq(Q.Get("questLevels"), false)
end

-- leave the shared globals as found (the skin tests read the chat functions)
local KEEP = { "IsInGroup", "IsInRaid", "GetTime", "LE_PARTY_CATEGORY_HOME", "C_ChatInfo", "GetGameMessageInfo", "SendChatMessage", "TorporSimDB", "TorporSimCharDB" }
for name, fn in pairs(T) do
    T[name] = function(...)
        local saved = {}
        for _, k in ipairs(KEEP) do saved[k] = _G[k] end
        local r = { pcall(fn, ...) }
        for _, k in ipairs(KEEP) do _G[k] = saved[k] end
        if not r[1] then error(r[2], 0) end
        return unpack(r, 2)
    end
end

return T
