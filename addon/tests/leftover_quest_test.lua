-- F273 leftover quest items (LeftoverQuests.lua, spec naowh-questing-automation 4.11 + naowh-loot-and-bags 4.9): quest items whose every
-- learned quest is turned in; delete one stack per click, arm then confirm on the same row within 5 s; never automatic; John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- bags[bag][slot] = { id, n }; items[id] = class id; done/log = sets of quest ids
local function setup(o)
    o = o or {}
    Mock.reset()
    local said, calls, now = {}, {}, { t = 100 }
    _G.print = function(s) said[#said + 1] = tostring(s) end
    _G.CreateFrame = nil
    _G.TorporSimDB = {}
    _G.InCombatLockdown = function() return o.combat or false end
    _G.GetTime = function() return now.t end
    local bags = o.bags or { [0] = { [1] = { 100, 1 }, [2] = { 200, 3 } } }
    _G.C_Container = {
        GetContainerNumSlots = function(b) return bags[b] and 4 or 0 end,
        GetContainerItemInfo = function(b, s)
            local e = bags[b] and bags[b][s]
            return e and { itemID = e[1], stackCount = e[2], hyperlink = "|Hitem:" .. e[1] .. "|h[Item" .. e[1] .. "]|h", iconFileID = 1 } or nil
        end,
        PickupContainerItem = function(b, s) calls[#calls + 1] = "pick:" .. b .. ":" .. s end,
    }
    _G.C_Item = { GetItemInfoInstant = function(id) return id, "x", "y", "", 1, (o.class or { [100] = 12, [200] = 0 })[id] or 0 end }
    _G.ClearCursor = function() calls[#calls + 1] = "clear" end
    _G.DeleteCursorItem = function() calls[#calls + 1] = "delete" end
    _G.C_QuestLog = {
        IsQuestFlaggedCompleted = function(q) return (o.done or { [7] = true })[q] or false end,
        GetLogIndexForQuestID = function(q) return (o.log or {})[q] and 1 or nil end,
    }
    _G.C_Item.GetItemNameByID = function(id) return "Item" .. id end
    _G.C_QuestLog.GetNumQuestLogEntries = function() return #(o.qlog or {}) end
    _G.C_QuestLog.GetInfo = function(i) return { questID = 1000 + i, isHeader = false } end
    _G.GetNumQuestLeaderBoards = function(i) return #o.qlog[i] end
    _G.GetQuestObjectiveInfo = function(q, j) local e = o.qlog[q - 1000][j]; return e[1], e[2] or "item", e[3] or false end
    local ns = Mock.load("Json", "Settings", "Tools", "LeftoverQuests")
    _G.TorporSimDB.item_to_quests = o.links or { [100] = { 7 } }
    return ns, said, calls, now
end

function T.test_lists_only_quest_items_with_all_quests_done()
    local ns = setup()
    local r = ns.LeftoverQuests.List()
    eq(#r, 1); eq(r[1].itemID, 100); eq(r[1].bag, 0); eq(r[1].slot, 1)
end

function T.test_no_learned_link_never_listed()
    local ns = setup({ links = {} })
    eq(#ns.LeftoverQuests.List(), 0)
end

function T.test_abandoned_or_in_log_or_partly_done_not_listed()
    local ns = setup({ done = {}, links = { [100] = { 7 } } })
    eq(#ns.LeftoverQuests.List(), 0, "abandoned (not completed)")
    ns = setup({ log = { [7] = true } })
    eq(#ns.LeftoverQuests.List(), 0, "still in log")
    ns = setup({ links = { [100] = { 7, 8 } } })
    eq(#ns.LeftoverQuests.List(), 0, "second quest not done")
end

function T.test_data_says_undone_quest_needs_it()
    local ns = setup()
    ns.QuestGraph = { ItemNeeds = function(id) return id == 100 and { 9 } or nil end }
    eq(#ns.LeftoverQuests.List(), 0)
end

function T.test_in_progress_quest_objective_needs_item_not_listed()
    local ns = setup({ qlog = { { { "Item100: 0/3" } } } })
    eq(#ns.LeftoverQuests.List(), 0, "unfinished objective names the item")
    ns = setup({ qlog = { { { "Item100: 3/3", "item", true } } } })
    eq(#ns.LeftoverQuests.List(), 1, "finished objective does not block")
    ns = setup({ qlog = { { { "Slay wolves: 0/3", "monster" } } } })
    eq(#ns.LeftoverQuests.List(), 1, "unrelated objective")
end

function T.test_objective_scan_unavailable_fails_closed()
    local ns = setup()
    _G.GetQuestObjectiveInfo = nil
    eq(#ns.LeftoverQuests.List(), 0)
end

function T.test_first_click_arms_second_deletes()
    local ns, said, calls, now = setup()
    local LQ = ns.LeftoverQuests
    local row = LQ.List()[1]
    eq(LQ.Click(row), "armed"); eq(#calls, 0, "nothing deleted by first click")
    now.t = 103
    eq(LQ.Click(LQ.List()[1]), "deleted")
    eq(table.concat(calls, ","), "clear,pick:0:1,delete")
end

function T.test_confirm_expires_after_5s_and_other_row_rearms()
    local ns, _, calls, now = setup({ bags = { [0] = { [1] = { 100, 1 }, [2] = { 100, 2 } } } })
    local LQ = ns.LeftoverQuests
    eq(LQ.Click(LQ.List()[1]), "armed")
    now.t = 106
    eq(LQ.Click(LQ.List()[1]), "armed", "too late: arms again")
    eq(LQ.Click(LQ.List()[2]), "armed", "other row")
    eq(#calls, 0)
end

function T.test_slot_changed_cancels()
    local ns, _, calls = setup()
    local LQ = ns.LeftoverQuests
    LQ.Click(LQ.List()[1])
    _G.C_Container.GetContainerItemInfo = function() return { itemID = 555, stackCount = 1 } end
    local r = LQ.Click({ bag = 0, slot = 1, itemID = 100, count = 1 })
    eq(r, nil); eq(#calls, 0)
end

function T.test_never_in_combat()
    local ns, _, calls = setup({ combat = true })
    local LQ = ns.LeftoverQuests
    eq(LQ.Click(LQ.List()[1]), nil); eq(LQ.Click(LQ.List()[1]), nil); eq(#calls, 0)
end

function T.test_reagent_bag_5_scanned()
    local ns = setup({ bags = { [5] = { [1] = { 100, 1 } } } })
    eq(ns.LeftoverQuests.List()[1].bag, 5)
end

function T.test_learn_links_items_arriving_after_accept()
    local ns, _, _, now = setup({ links = {}, bags = { [0] = { [2] = { 200, 1 } } }, class = { [100] = 12, [200] = 0 } })
    local LQ = ns.LeftoverQuests
    LQ.Snapshot()
    LQ.OnQuestAccepted(7)
    _G.C_Container.GetContainerItemInfo = function(b, s) if b == 0 and s == 1 then return { itemID = 100, stackCount = 1 } end if b == 0 and s == 2 then return { itemID = 200, stackCount = 1 } end end
    now.t = 101
    LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[100][1], 7)
    eq(_G.TorporSimDB.item_to_quests[200], nil, "not a quest item")
end

function T.test_learn_window_3s()
    local ns, _, _, now = setup({ links = {} })
    local LQ = ns.LeftoverQuests
    LQ.Snapshot(); LQ.OnQuestAccepted(7)
    now.t = 105
    LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[100], nil)
end

local function learnSetup(bags2)
    local ns, _, _, now = setup({ links = {}, bags = { [0] = { [1] = { 100, 2 }, [2] = { 200, 1 } } }, class = { [100] = 12, [200] = 0, [101] = 12, [102] = 12 } })
    local LQ = ns.LeftoverQuests
    LQ.OnQuestAccepted(7)
    return ns, LQ, now
end
function T.test_item_moved_between_slots_not_linked()
    local ns, LQ, now = learnSetup()
    _G.C_Container.GetContainerItemInfo = function(b, s)
        if b == 0 and s == 3 then return { itemID = 100, stackCount = 2 } end
        if b == 0 and s == 2 then return { itemID = 200, stackCount = 1 } end
    end
    now.t = 101
    LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[100], nil)
end

function T.test_count_rise_of_existing_item_not_linked()
    local ns, LQ, now = learnSetup()
    _G.C_Container.GetContainerItemInfo = function(b, s)
        if b == 0 and s == 1 then return { itemID = 100, stackCount = 5 } end
    end
    now.t = 101
    LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[100], nil)
end

function T.test_second_quest_in_window_not_linked_and_only_first_update_learns()
    local ns, LQ, now = learnSetup()
    now.t = 101
    LQ.OnQuestAccepted(8)
    _G.C_Container.GetContainerItemInfo = function(b, s)
        if b == 0 and s == 3 then return { itemID = 101, stackCount = 1 } end
    end
    LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[101], nil, "ambiguous")
    now.t = 110
    LQ.OnQuestAccepted(10)
    _G.C_Container.GetContainerItemInfo = function(bb, ss) if bb == 0 and ss == 4 then return { itemID = 102, stackCount = 1 } end end
    LQ.OnBagUpdate(); LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[102][1], 10, "new item after a lone accept")
    eq(#_G.TorporSimDB.item_to_quests[102], 1, "learned once")
end

function T.test_no_learning_in_combat_and_clock_zero_cancels_arm()
    local ns, LQ, now = learnSetup()
    _G.InCombatLockdown = function() return true end
    _G.C_Container.GetContainerItemInfo = function(b, s) if b == 0 and s == 3 then return { itemID = 101, stackCount = 1 } end end
    now.t = 101
    LQ.OnBagUpdate()
    eq(_G.TorporSimDB.item_to_quests[101], nil)
    local ns2 = setup(); now = nil
    _G.GetTime = function() return 0 end
    eq(ns2.LeftoverQuests.Click(ns2.LeftoverQuests.List()[1]), nil)
end

function T.test_john_tools_read_and_prepare_only()
    local ns, _, calls = setup()
    local TL = ns.Tools
    assert(TL.reg["leftover.list"] and TL.reg["leftover.list"].kind == "read")
    local p = TL.reg["leftover.prepare_delete"]
    assert(p and p.kind == "prepare", "delete is a prepared button")
    local res = TL.reg["leftover.list"].run({})
    eq(res.n, 1)
    local b = p.run({ item = 100 })
    eq(#calls, 0, "preparing deletes nothing"); assert(type(b.click) == "function")
end

return T
