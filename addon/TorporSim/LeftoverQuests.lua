-- TorporSim: leftover quest items (4.20, F273; spec naowh-questing-automation 4.11 + naowh-loot-and-bags 4.9, clean room). Lists quest items in
-- the bags whose every learned quest is handed in (and none is in the log or needed by an undone quest in our data), and deletes ONE stack
-- per click: first click arms the row and says what will go, a second click on the same row within 5 s picks it up and deletes it. Never
-- automatic, never in combat; the slot is re-read at the second click and any change cancels. Links item -> quest are learned from items
-- that land in the bags within 3 s of accepting a quest (TorporSimDB.item_to_quests, account-wide, local only: never sent anywhere).
-- A quest that was abandoned is not completed, so its item is never offered. No learned link: no row (destroying a quest-given item
-- abandons its quest). Lua 5.1.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local LQ = {}
ns.LeftoverQuests = LQ
LQ.CONFIRM_S, LQ.LEARN_S, LQ.MAX_LINKS = 5, 3, 8
local QUEST_CLASS = 12 -- the item class of quest items
local BAGS = { 0, 1, 2, 3, 4, 5 } -- bag 5 is the reagent bag on Forever

local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function say(s) if _G.print then _G.print("|cff66B3FFTorporSim|r " .. s) end end
local function links()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.item_to_quests) ~= "table" then d.item_to_quests = {} end
    return d.item_to_quests
end

local function isQuestItem(id)
    local C = _G.C_Item
    local _, _, _, _, _, class = pc(C and C.GetItemInfoInstant or _G.GetItemInfoInstant, id)
    return class == QUEST_CLASS
end
local function slotInfo(bag, slot)
    local CC = _G.C_Container
    local i = pc(CC and CC.GetContainerItemInfo or _G.GetContainerItemInfo, bag, slot)
    if type(i) ~= "table" then return nil end
    local id = tonumber(NS(i.itemID))
    if not id then return nil end
    return { itemID = id, stackCount = tonumber(NS(i.stackCount)), hyperlink = NS(i.hyperlink), iconFileID = NS(i.iconFileID) }
end
-- every occupied slot: fn(bag, slot, info)
local function eachSlot(fn)
    local CC = _G.C_Container
    for _, b in ipairs(BAGS) do
        local n = tonumber(pc(CC and CC.GetContainerNumSlots or _G.GetContainerNumSlots, b)) or 0
        for s = 1, n do
            local i = slotInfo(b, s)
            if i then fn(b, s, i) end
        end
    end
end

local function done(q)
    local Q = _G.C_QuestLog
    return pc(Q and Q.IsQuestFlaggedCompleted or _G.IsQuestFlaggedCompleted, q) == true
end
local function inLog(q)
    local Q = _G.C_QuestLog
    return (tonumber(pc(Q and Q.GetLogIndexForQuestID or _G.GetQuestLogIndexByID, q)) or 0) > 0
end
-- Fail closed: is an unfinished objective in the quest log naming this item? -> true | false | nil (scan unavailable)
local function itemNameOf(id)
    local C = _G.C_Item
    local n = pc(C and C.GetItemNameByID or _G.GetItemInfo, id)
    if type(n) == "string" and n ~= "" then return n end
    return nil
end
local function logNeeds(itemID)
    local name = itemNameOf(itemID)
    local Q = _G.C_QuestLog
    local count = tonumber(pc(Q and Q.GetNumQuestLogEntries or _G.GetNumQuestLogEntries))
    local nb, obj = _G.GetNumQuestLeaderBoards, _G.GetQuestObjectiveInfo
    if not name or not count or type(nb) ~= "function" or type(obj) ~= "function" or not (Q and Q.GetInfo) then return nil end
    for i = 1, count do
        local info = pc(Q.GetInfo, i)
        if type(info) == "table" and not info.isHeader and info.questID then
            local n = tonumber(pc(nb, i))
            if not n then return nil end
            for j = 1, n do
                local text, typ, fin = pc(obj, info.questID, j, false)
                if type(text) ~= "string" then return nil end
                if not fin and (typ == "item" or typ == nil) and text:find(name, 1, true) then return true end
            end
        end
    end
    return false
end
-- an item is a leftover when it has learned quests and all are completed and out of the log, and no undone quest needs it
function LQ.IsLeftover(itemID)
    local l = links()[itemID]
    if type(l) ~= "table" or #l == 0 then return false end
    for _, q in ipairs(l) do
        if not done(q) or inLog(q) then return false end
    end
    local QG = ns.QuestGraph
    if QG and type(QG.ItemNeeds) == "function" then
        local need = pc(QG.ItemNeeds, itemID)
        if type(need) ~= "table" then return false end
        for _, q in ipairs(need) do
            if not done(q) then return false end
        end
        return true
    end
    return logNeeds(itemID) == false
end

-- -> { { bag, slot, itemID, count, link } } (one row per stack)
function LQ.List()
    local out = {}
    if inCombat() then return out end
    eachSlot(function(b, s, i)
        if isQuestItem(i.itemID) and LQ.IsLeftover(i.itemID) then
            out[#out + 1] = { bag = b, slot = s, itemID = i.itemID, count = tonumber(i.stackCount) or 1, link = i.hyperlink, icon = i.iconFileID }
        end
    end)
    return out
end

---------------------------------------------------------------- delete: arm, then confirm (hardware click each)
local armed -- { bag, slot, itemID, count, t }
function LQ.Armed() return armed end
function LQ.Disarm() armed = nil end
-- row = a List() row. -> "armed" | "deleted" | nil (cancelled: combat, or the slot changed)
function LQ.Click(row)
    if type(row) ~= "table" or inCombat() then armed = nil; return nil end
    local i = slotInfo(row.bag, row.slot)
    if not i or i.itemID ~= row.itemID or (tonumber(i.stackCount) or 1) ~= (row.count or 1) or not LQ.IsLeftover(row.itemID) then
        armed = nil
        return nil
    end
    local t = clock()
    if t == 0 then armed = nil; return nil end
    local same = armed and armed.bag == row.bag and armed.slot == row.slot and armed.itemID == row.itemID and armed.count == (row.count or 1)
    if same and t - armed.t <= LQ.CONFIRM_S then
        armed = nil
        pc(_G.ClearCursor)
        pc(_G.C_Container and _G.C_Container.PickupContainerItem or _G.PickupContainerItem, row.bag, row.slot)
        pc(_G.DeleteCursorItem)
        say(string.format("Deleted %s (x%.0f), its quest is handed in.", tostring(i.hyperlink or row.itemID), tonumber(i.stackCount) or 1))
        return "deleted"
    end
    armed = { bag = row.bag, slot = row.slot, itemID = row.itemID, count = row.count or 1, t = t }
    say(string.format("%s (x%.0f) goes if you click it again within %.0f s. Its quest is handed in.", tostring(i.hyperlink or row.itemID), tonumber(i.stackCount) or 1, LQ.CONFIRM_S))
    return "armed"
end

---------------------------------------------------------------- learn item -> quest links
local snap, recent = {}, nil -- snap[itemID] = total count in the bags; recent = { q, t, ambiguous }
local function counts()
    local c = {}
    eachSlot(function(_, _, i) c[i.itemID] = (c[i.itemID] or 0) + (i.stackCount or 1) end)
    return c
end
function LQ.Snapshot() snap = counts() end
function LQ.OnQuestAccepted(q)
    q = tonumber(q)
    if not q then return end
    local t = clock()
    local amb = recent ~= nil and t - recent.t <= LQ.LEARN_S -- a second quest inside the window: cannot tell whose item
    LQ.Snapshot()
    recent = { q = q, t = t, ambiguous = amb }
end
local function learn(itemID, q)
    local l = links()
    l[itemID] = l[itemID] or {}
    for _, x in ipairs(l[itemID]) do if x == q then return end end
    if #l[itemID] < LQ.MAX_LINKS then l[itemID][#l[itemID] + 1] = q end
end
LQ.Learn = learn
function LQ.OnBagUpdate()
    if not recent then return end
    local r = recent
    recent = nil -- only the first BAG_UPDATE_DELAYED after the accept can teach
    if clock() - r.t > LQ.LEARN_S or r.ambiguous or inCombat() then return end
    local before = snap
    snap = counts()
    for id in pairs(snap) do
        if before[id] == nil and isQuestItem(id) then learn(id, r.q) end -- items already held anywhere (sort, swap, restack, loot) never link
    end
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "QUEST_ACCEPTED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_DISABLED" }) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, ev, a, b)
        if ev == "QUEST_ACCEPTED" then LQ.OnQuestAccepted(b or a)
        elseif ev == "BAG_UPDATE_DELAYED" then LQ.OnBagUpdate()
        else LQ.Disarm() end
    end)
end

---------------------------------------------------------------- John tools (F300): read the list; the delete is only a prepared button that ARMS
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("leftover.list", { kind = "read", desc = "Quest items in the bags whose quests are all handed in (can be deleted by the player from the Quests tab)",
        returns = "{ n, items = { { id, count } } }",
        run = function()
            local l, items = LQ.List(), {}
            for i, r in ipairs(l) do if i <= 5 then items[#items + 1] = { id = r.itemID, count = r.count } end end
            return { n = #l, items = items }
        end })
    Tools.Register("leftover.prepare_delete", { kind = "prepare", desc = "Prepare a button that shows which leftover quest item stack would go; the player confirms in the Quests tab",
        args = { item = { type = "id", req = true } }, returns = "{ prepared = label }",
        run = function(a)
            for _, r in ipairs(LQ.List()) do
                if r.itemID == a.item then
                    return { label = "Arm delete of leftover item " .. tostring(a.item), click = function() LQ.Click(r) end }
                end
            end
            error("not a leftover item", 0)
        end })
end

return LQ
