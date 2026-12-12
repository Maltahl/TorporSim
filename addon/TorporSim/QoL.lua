-- TorporSim QoL (4.20 money-qol): small opt-in conveniences, settings in TorporSimDB.settings.qol, rows in /tsim options.
--   F284 writs and crates: accept and hand in only writ and sealed-crate quests (guild pack G.favor); off by default, Shift on
--        open skips, never in combat, never a reward choice (spec naowh-writs-orders.md section 4).
--   F272 quest automation: accept / hand in / share / skip grey for every quest, this class's saved reward pick (Alt-click a
--        reward, Overlay.lua), Shift suspends (or triggers); never in combat (spec naowh-questing-automation.md 4.1-4.5).
--   F261 trade spam filter: hides gold/boost/carry/port-for-gold/guild-recruit lines and 60 s repeats in Trade (General and
--        LookingForGroup with the extra option); never self, group, guild, friends; secret author/text skipped; one verdict per
--        line ID for every chat frame; the last 50 hidden lines in /tsim spam (spec naowh-chat-social.md). Our own word list.
--   F264 game settings card: spell queue window, cursor clip in combat (crash-safe: restored at the next login), tutorials off,
--        drunk blur off, names over heads. The player's prior value is saved once (TorporSimDB.qolSaved) and comes back when the
--        box is cleared; a CVar the client lacks gets no row; nothing changes in combat (spec naowh-interface-small.md D, E, G).
--   F262 zones in chat: a known speaker's zone and level in front of Trade/General/guild/officer/whisper lines (guild roster, group,
--        friends, /who; runtime only, never sent), and ", <zone>" after a subzone in one-result /who lines (guild pack G.who).
--   F054 service gossip skip + fast loot (both off by default): a lone vendor/trainer/banker/auctioneer/stable option on an NPC
--        with no quest is selected once per dialog; fast loot takes the slots of a corpse window 0.05 s apart and leaves anything
--        it cannot take cleanly in the window. Never in combat (gossip), Shift pauses, nothing on quest NPCs (spec
--        naowh-questing-automation.md 4.6, naowh-loot-small.md). Settings rows and John tools below.
--   F088 stranger duel / party-invite decliner + party-only quest-share accept: opt-in, off by default, never auto-invites
--        (spec naowh-questing-small.md section 1).
--   F180 whisper keyword invite: a guildmate/friend/Battle.net friend whispering "inv" or "layer" gets one invite; opt-in, off by default,
--        never strangers, out of combat, shared 2 s action lock (ns.ActionLock). John can only switch it off.
--   F280 buff thank-you emote: opt-in (default off), a /thank emote at a player who buffs me; out of combat, rate limited, nothing sent.
--   F154 Tarnished Undermine Real: after the day's first kill of a boss in BRD/BRS/DM/Scholo/Strat a pulsing icon says to loot
--        the corpse; it clears on that corpse's loot, a click or leaving. Boss NPC learned from the loot that held the Real; three
--        kills without one stop the reminder for that boss (spec naowh-utilities-small.md A).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Q = {}
ns.QoL = Q

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or os.time() end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function fighting() return pc(_G.InCombatLockdown) and true or false end

---------------------------------------------------------------- options
local DEF = { questProgress = false, questProgressDone = false, questLevels = false, thanks = false, gossipSkip = false, fastLoot = false, writAuto = false, questAccept = false, questTurnIn = false, strangerDuel = false, strangerInvite = false, whisperInvite = false, questShare = false, questSkipGrey = false,
    questMod = "suspend", spam = true, spamGeneral = false, zones = true, who = true, bgRelease = false }
local function opts()
    local d = adb()
    d.settings = type(d.settings) == "table" and d.settings or {}
    d.settings.qol = type(d.settings.qol) == "table" and d.settings.qol or {}
    return d.settings.qol
end
function Q.Get(k) local v = opts()[k]; if v == nil then return DEF[k] end return v end
function Q.Set(k, v) opts()[k] = v; return v end

---------------------------------------------------------------- F284 writs and crates
function Q.WritQuests()
    local F = ns.Favor
    local d = F and F.Data and F.Data()
    local set = {}
    for _, w in ipairs(type(d) == "table" and d.writs or {}) do if num(w.q) then set[num(w.q)] = true end end
    for _, s in ipairs(type(d) == "table" and d.sealed or {}) do if num(s.q) then set[num(s.q)] = true end end
    return set
end
local function writOK() return Q.Get("writAuto") and not fighting() and not pc(_G.IsShiftKeyDown) end
local function questID() return num(pc(_G.GetQuestID)) end
local H = {}
-- the writ rule and the F272 rule share the dialog handlers: one select per dialog event, writs first; each -> true when it acted
local function writGossip()
    if not writOK() then return end
    local G, set = _G.C_GossipInfo, Q.WritQuests()
    if not G then return end
    for _, q in ipairs(pc(G.GetActiveQuests) or {}) do
        if type(q) == "table" and q.isComplete and set[num(q.questID) or 0] then pc(G.SelectActiveQuest, q.questID); return true end
    end
    for _, q in ipairs(pc(G.GetAvailableQuests) or {}) do
        if type(q) == "table" and set[num(q.questID) or 0] then pc(G.SelectAvailableQuest, q.questID); return true end
    end
end

---------------------------------------------------------------- F054 service gossip skip
-- client gossip icon files of the service NPCs we skip for (a probe on Forever: ids come from GetFileIDFromPath at run time; without
-- it, or for an icon not in this list, nothing happens). The innkeeper's bind, the generic icon and flight masters are left alone.
Q.SERVICE_ICONS = { "Interface\\GossipFrame\\VendorGossipIcon", "Interface\\GossipFrame\\TrainerGossipIcon",
    "Interface\\GossipFrame\\BankerGossipIcon", "Interface\\GossipFrame\\AuctioneerGossipIcon", "Interface\\GossipFrame\\StableMasterGossipIcon" }
local skipped = false -- one select per dialog; GOSSIP_CLOSED re-arms
function Q.ServiceIconIDs()
    local f, set = _G.GetFileIDFromPath, {}
    if type(f) ~= "function" then return set end
    for _, p in ipairs(Q.SERVICE_ICONS) do local id = num(pc(f, p)); if id then set[id] = true end end
    return set
end
local function listOf(fn) -- a readable list or nil (never a guess: unreadable means "has quests" for our purpose)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn)
    if ok and type(v) == "table" and not secret(v) then return v end
end
local function serviceGossip()
    if skipped or not Q.Get("gossipSkip") or fighting() or pc(_G.IsShiftKeyDown) then return end
    local G = _G.C_GossipInfo
    if type(G) ~= "table" then return end
    local av, ac, opts = listOf(G.GetAvailableQuests), listOf(G.GetActiveQuests), listOf(G.GetOptions)
    if not av or not ac or not opts or #av > 0 or #ac > 0 or #opts ~= 1 then return end -- never on a quest NPC; several options: the player picks
    local o = opts[1]
    if type(o) ~= "table" then return end
    local id, icon = num(o.gossipOptionID), num(o.icon)
    if secret(o.gossipOptionID) or secret(o.icon) or not id or not icon or not Q.ServiceIconIDs()[icon] then return end
    skipped = true
    pc(G.SelectOption, id)
end
H.GOSSIP_CLOSED = function() skipped = false end
H.PLAYER_INTERACTION_MANAGER_FRAME_HIDE = function() skipped = false end

---------------------------------------------------------------- F054 fast loot
-- LOOT_READY: take each item and coin slot 0.05 s apart. The Blizzard window is never hidden or replaced: what we leave stays in it.
-- Left alone: locked slots, a master-loot window, item slots with full bags (coin still goes), anything unreadable.
local lootToken = 0
local function freeBagSlots()
    local C, n = _G.C_Container, 0
    if not C or type(C.GetContainerNumFreeSlots) ~= "function" then return 0 end
    for bag = 0, 4 do n = n + (num(pc(C.GetContainerNumFreeSlots, bag)) or 0) end
    return n
end
function Q.LootSlots()
    local out, free = {}, nil
    for i = 1, num(pc(_G.GetNumLootItems)) or 0 do
        local ty = num(pc(_G.GetLootSlotType, i)) or 0
        local locked = select(6, pc(_G.GetLootSlotInfo, i))
        if ty == 1 then free = free or freeBagSlots() end
        if (ty == 2 or ty == 3 or (ty == 1 and free > 0)) and not locked then out[#out + 1] = i end
    end
    return out
end
H.LOOT_READY = function()
    if not Q.Get("fastLoot") or pc(_G.IsShiftKeyDown) then return end
    if type(_G.GetLootMethod) == "function" and pc(_G.GetLootMethod) == "master" then return end
    lootToken = lootToken + 1
    local tok, C = lootToken, _G.C_Timer
    if not C or type(C.After) ~= "function" then return end
    for n, i in ipairs(Q.LootSlots()) do
        pc(C.After, 0.05 * n, function() if tok == lootToken then pc(_G.LootSlot, i) end end)
    end
end
H.LOOT_CLOSED = function() lootToken = lootToken + 1 end
local function writGreeting() -- the old greeting frame (index based)
    if not writOK() then return end
    local set = Q.WritQuests()
    for i = 1, num(pc(_G.GetNumActiveQuests)) or 0 do
        local id = num(pc(_G.GetActiveQuestID, i))
        if id and set[id] then pc(_G.SelectActiveQuest, i); return true end
    end
    for i = 1, num(pc(_G.GetNumAvailableQuests)) or 0 do
        local id = num(select(5, pc(_G.GetAvailableQuestInfo, i)))
        if id and set[id] then pc(_G.SelectAvailableQuest, i); return true end
    end
end
local function writQuest() return writOK() and Q.WritQuests()[questID() or 0] end

---------------------------------------------------------------- F272 quest automation (spec naowh-questing-automation.md 4.1-4.5)
-- Every quest: hand in the first finished one, else open the first available (not grey when skip grey is on); accept; continue;
-- take the reward when there is no real choice or this class's saved pick is offered. Gold-cost quests stay at the reward step.
-- Shift suspends (questMod "trigger": only with Shift). Never in combat. Share once after accepting, never a quest shared with us.
local function questOK()
    if fighting() then return false end
    local shift = pc(_G.IsShiftKeyDown) and true or false
    if Q.Get("questMod") == "trigger" then return shift end
    return not shift
end
local function grey(id) return Q.Get("questSkipGrey") and id and pc(_G.C_QuestLog and _G.C_QuestLog.IsQuestTrivial, id) and true or false end
local function myClass() return select(2, pc(_G.UnitClass, "player")) or "?" end
local function picks(make)
    local d = adb()
    if type(d.questPicks) ~= "table" then if not make then return nil end d.questPicks = {} end
    local c = myClass()
    if type(d.questPicks[c]) ~= "table" then if not make then return nil end d.questPicks[c] = {} end
    return d.questPicks[c]
end
function Q.Pick(qid) local p = picks(); return p and qid and num(p[qid]) or nil end
function Q.SavePick(qid, itemID)
    qid, itemID = num(qid), num(itemID)
    if not qid or not itemID then return nil end
    picks(true)[qid] = itemID
    return true
end
function Q.Picks() return picks() or {} end
function Q.ClearPicks()
    local p, n = picks(), 0
    if p then for k in pairs(p) do p[k] = nil; n = n + 1 end end
    return n
end
local sharedIn, pushed = {}, {} -- session: quests a player shared with us; quests we pushed
local function questGossip()
    local G = _G.C_GossipInfo
    if not G or not questOK() then return end
    if Q.Get("questTurnIn") then
        for _, q in ipairs(pc(G.GetActiveQuests) or {}) do
            if type(q) == "table" and q.isComplete and num(q.questID) then pc(G.SelectActiveQuest, q.questID); return true end
        end
    end
    if Q.Get("questAccept") then
        for _, q in ipairs(pc(G.GetAvailableQuests) or {}) do
            if type(q) == "table" and num(q.questID) and not (q.isTrivial and Q.Get("questSkipGrey")) then pc(G.SelectAvailableQuest, q.questID); return true end
        end
    end
end
local function questGreeting()
    if not questOK() then return end
    if Q.Get("questTurnIn") then
        for i = 1, num(pc(_G.GetNumActiveQuests)) or 0 do
            if select(2, pc(_G.GetActiveTitle, i)) then pc(_G.SelectActiveQuest, i); return true end
        end
    end
    if Q.Get("questAccept") then
        for i = 1, num(pc(_G.GetNumAvailableQuests)) or 0 do
            if not (pc(_G.GetAvailableQuestInfo, i) and Q.Get("questSkipGrey")) then pc(_G.SelectAvailableQuest, i); return true end
        end
    end
end
local function itemOf(l) return type(l) == "string" and num(l:match("item:(%d+)")) or nil end
-- -> the choice index to take on the reward step, or nil to wait for the player
function Q.RewardChoice(qid)
    if (num(pc(_G.GetQuestMoneyToGet)) or 0) > 0 then return nil end
    local n = num(pc(_G.GetNumQuestChoices)) or 0
    if n <= 1 then return n end
    local want = Q.Pick(qid)
    if not want then return nil end
    for i = 1, n do if itemOf(pc(_G.GetQuestItemLink, "choice", i)) == want then return i end end
end
H.GOSSIP_SHOW = function()
    local acted = writGossip() or questGossip()
    if not acted then serviceGossip() end
    return acted
end
H.QUEST_GREETING = function() return writGreeting() or questGreeting() end
H.QUEST_DETAIL = function()
    local id = questID()
    if id and pc(_G.UnitIsPlayer, "questnpc") then sharedIn[id] = true end
    if writQuest() or (Q.Get("questAccept") and questOK() and not grey(id)) then pc(_G.AcceptQuest) end
end
H.QUEST_PROGRESS = function()
    if (writQuest() or (Q.Get("questTurnIn") and questOK())) and pc(_G.IsQuestCompletable) then pc(_G.CompleteQuest) end
end
H.QUEST_COMPLETE = function()
    if writQuest() and (num(pc(_G.GetNumQuestChoices)) or 0) == 0 then return pc(_G.GetQuestReward, 0) end
    if not (Q.Get("questTurnIn") and questOK()) then return end
    local i = Q.RewardChoice(questID())
    if i then pc(_G.GetQuestReward, i) end
end
H.QUEST_ACCEPTED = function(...)
    local id = num(select(select("#", ...), ...)) -- Forever: questID; Classic: index, questID
    if not id or not Q.Get("questShare") or sharedIn[id] or pushed[id] or fighting() or not pc(_G.IsInGroup) then return end
    local C = _G.C_QuestLog
    if not (C and pc(C.IsPushableQuest, id)) or type(_G.QuestLogPushQuest) ~= "function" then return end
    pushed[id] = true
    if C.SetSelectedQuest then pc(C.SetSelectedQuest, id) end
    pc(_G.QuestLogPushQuest)
end

---------------------------------------------------------------- F274 party quest progress lines + quest levels in chat (off by default)
-- the game's own progress line, matched by its message type (GetGameMessageInfo name), never by its text (spec 4.12)
Q.PROGRESS_TYPES = { ERR_QUEST_ADD_KILL_SII = true, ERR_QUEST_ADD_ITEM_SII = true, ERR_QUEST_ADD_FOUND_SII = true,
    ERR_QUEST_ADD_PLAYER_KILL_SII = true, ERR_QUEST_OBJECTIVE_COMPLETE_S = "named" }
local function chatLocked() local C = _G.C_ChatInfo; return (C and pc(C.InChatMessagingLockdown)) and true or false end
local lastSay = { text = nil, t = 0 }
function Q.ProgressSay(mtype, text)
    if not Q.Get("questProgress") or secret(mtype) or secret(text) or type(text) ~= "string" or text == "" then return false end
    local ok, name = pcall(function() return (_G.GetGameMessageInfo(mtype)) end)
    local kind = ok and type(name) == "string" and Q.PROGRESS_TYPES[name]
    if not kind then return false end
    -- home party only: an instance-only group (LFG, follower) has no PARTY channel; a raid's party channel reaches one subgroup
    local home = _G.LE_PARTY_CATEGORY_HOME
    if not (home and pc(_G.IsInGroup, home) or (not home and pc(_G.IsInGroup))) or pc(_G.IsInRaid) or chatLocked() then return false end
    local now = num(pc(_G.GetTime))
    if now and lastSay.text == text and now - lastSay.t < 1 then return false end -- same line twice within ~1s
    if Q.Get("questProgressDone") and kind ~= "named" then
        local a, b = text:match("(%d+)%s*/%s*(%d+)%s*[%)%]]?%s*$")
        if not a or a ~= b then return false end
    end
    if type(_G.SendChatMessage) ~= "function" then return false end
    if not pcall(_G.SendChatMessage, text, "PARTY") then return false end
    lastSay.text, lastSay.t = text, now or 0
    return true
end
H.UI_INFO_MESSAGE = function(mtype, text) Q.ProgressSay(mtype, text) end
-- "[level] Title" in quest links; level <= 0 is a scaling quest (left alone); a title that already starts with a level is kept (spec 4.13)
local QL_EVENTS = { "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER",
    "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM",
    "CHAT_MSG_CHANNEL" }
function Q.QuestLevelFilter(_, _, msg, ...)
    if not Q.Get("questLevels") or secret(msg) or type(msg) ~= "string" or not msg:find("|Hquest:", 1, true) then return false end
    local out = msg:gsub("(|Hquest:%d+:(%-?%d+)[^|]*|h)%[(.-)%]|h", function(head, lvl, title)
        lvl = num(lvl)
        if not lvl or lvl <= 0 or title:find("^%[%d+%]") then return nil end
        return string.format("%s[[%.0f] %s]|h", head, lvl, title)
    end)
    if out == msg then return false end
    return false, out, ...
end

---------------------------------------------------------------- F261 trade spam filter
-- our own list: phrases are matched as whole words on the normalised line (lowercase, links to their names, punctuation to spaces)
Q.SPAM = { "cheap gold", "buy gold", "gold for sale", "wts gold", "selling gold", "gold delivery", "fast delivery", "www", "boost", "boosts",
    "boosting", "carries", "carry runs", "wts carry", "selling carry", "power level", "power leveling", "power levelling", "powerlevel",
    "powerleveling", "levelling service", "leveling service" }
Q.RECRUIT = { "recruiting", "recruit", "recruits", "recruitment", "now accepting", "accepting new members", "seeking members",
    "looking for members", "lf members", "join us", "join our" }
Q.PORT = { "port", "ports", "portal", "portals" }
Q.PORT_PRICE = { " %d+ ?g ", " %d+ ?gold ", " tips? ", " wts ", " selling " }
function Q.Normalise(msg)
    local t = tostring(msg or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):lower()
    return " " .. t:gsub("[^%w<>]+", " "):gsub("%s+", " ") .. " "
end
local function has(t, list) for _, w in ipairs(list) do if t:find(" " .. w .. " ", 1, true) then return true end end return false end
local seen, seenN, verdicts, verdictN, hidden = {}, 0, {}, 0, {}
local byLine = {} -- F420: the last 100 hide verdicts { id (line ID), t, base (channel), g (GUID), m } for TorporSim Chat's folded "N hidden" count
local function shortName(n) return (tostring(n or ""):match("^[^-]+")) end
local function trusted(author, guid)
    -- Forever names (Export.lua): sender "First-Surname", roster "First Surname", UnitName "First", "Surname"
    if ns.IsMe then if ns.IsMe(author) then return true end
    elseif shortName(author) == shortName(pc(_G.UnitName, "player")) then return true end
    if ns.Comm and ns.Comm.InGuild and pc(ns.Comm.InGuild, author) then return true end
    local name = shortName(author)
    local GI = _G.C_GuildInfo
    if (GI and GI.MemberExistsByName and pc(GI.MemberExistsByName, name)) or pc(_G.IsGuildMember, name) then return true end
    if guid and pc(_G.IsGUIDInGroup, guid) then return true end
    if pc(_G.UnitInParty, name) or pc(_G.UnitInRaid, name) then return true end
    local F, B = _G.C_FriendList, _G.C_BattleNet
    if guid and F and F.IsFriend and pc(F.IsFriend, guid) then return true end
    if guid and B and B.GetAccountInfoByGUID and pc(B.GetAccountInfoByGUID, guid) then return true end
    return false
end
-- -> true to hide the line
function Q.SpamVerdict(msg, author, guid)
    if trusted(author, guid) then return false end
    local t = Q.Normalise(msg)
    local key, at = shortName(author) .. "\0" .. t, now()
    local last = seen[key]
    if not last then seenN = seenN + 1; if seenN > 500 then seen, seenN = {}, 1 end end
    seen[key] = at
    if last and at - last <= 60 then return true end
    if has(t, Q.SPAM) then return true end
    if (t:find(" guild ", 1, true) or t:find("<", 1, true)) and has(t, Q.RECRUIT) then return true end
    t = t:gsub(" dark portal ", " "):gsub(" summons? available ", " ")
    if has(t, Q.PORT) then for _, p in ipairs(Q.PORT_PRICE) do if t:find(p) then return true end end end
    return false
end
function Q.SpamFilter(_, _, msg, author, _, _, _, _, zoneChan, _, base, _, lineID, guid)
    if not Q.Get("spam") then return false end
    if secret(msg) or secret(author) or secret(lineID) or secret(guid) or secret(zoneChan) or secret(base) then return false end
    local ch, b = num(zoneChan), tostring(base or "")
    local trade, other
    if ch then trade, other = ch == 2, ch == 1 or ch == 26
    else trade, other = b:find("^Trade") ~= nil, (b:find("^General") or b:find("^LookingForGroup")) ~= nil end
    other = other and Q.Get("spamGeneral")
    if not (trade or other) then return false end
    local id = num(lineID)
    if id and verdicts[id] ~= nil then return verdicts[id] end
    local v = Q.SpamVerdict(msg, author, guid) and true or false
    if id then
        verdictN = verdictN + 1
        if verdictN > 500 then verdicts, verdictN = {}, 1 end
        verdicts[id] = v
    end
    local dup = false
    if v and not id then -- every chat frame runs the filter on the same line: a missing line ID must not count it again
        local last, t = byLine[#byLine], now()
        dup = last and last.id == false and last.t == t and last.m == tostring(msg) and last.g == guid and last.base == b and last.ch == ch
    end
    if v and not dup then
        table.insert(hidden, { t = now(), a = shortName(author), m = tostring(msg) })
        if #hidden > 50 then table.remove(hidden, 1) end
        table.insert(byLine, { id = id or false, t = now(), base = b, ch = ch, g = guid, m = tostring(msg) })
        if #byLine > 100 then table.remove(byLine, 1) end
    end
    return v
end
function Q.Hidden() return hidden end
-- public readers (F420): the hidden lines of the session, oldest first (never the guild/friends/group lines, they are never hidden)
function Q.HideVerdicts() local out = {}; for i, e in ipairs(byLine) do out[i] = e end; return out end
function Q.HideVerdict(id) for _, e in ipairs(byLine) do if e.id == id then return e end end end
function Q.SpamCommand()
    if #hidden == 0 then return say(L["The trade spam filter has hidden nothing this session."]) end
    say(string.format(L["Trade spam hidden this session (last %.0f):"], #hidden))
    for _, h in ipairs(hidden) do pcall(print, string.format("  [%s] %s: %s", (_G.date or os.date)("%H:%M", h.t), h.a, h.m)) end
end

---------------------------------------------------------------- F262 zones in chat + subzone -> zone in /who
-- A speaker's zone (and level) from what we already know: guild roster (online rows), group roster, friends, /who results and
-- one-result /who lines. Runtime only (never saved, never sent): name key -> { zone, level, t }, max 2,000, older than 15 min unused.
-- /who lines: the area after the last placeholder of the client's own WHO_LIST_FORMAT; a known subzone gets ", <zone>" (guild pack
-- G.who = { subzoneAreaID = zoneAreaID }, names from C_Map.GetAreaInfo on the first /who; names that collide in this language dropped).
-- ponytail: no clickable /who link on stranger whispers and no TorporSim-to-TorporSim zone ask yet (needs consent + comms; later row)
local ZONE_TTL, ZONE_MAX = 900, 2000
local zones, zoneN, alias = {}, 0, {} -- alias: first name -> full key (false when two characters share it)
local guildK = {} -- name keys read from the guild roster: John (chat.zone_of) answers for these only
local whoNames -- client subzone name -> client zone name, built once
local function nkey(n) if type(n) ~= "string" or secret(n) then return nil end return ns.NameKey and ns.NameKey(n) or n:lower() end
function Q.NoteZone(name, zone, level)
    local k = nkey(name)
    if not k or type(zone) ~= "string" or secret(zone) or zone == "" then return end
    if whoNames and whoNames[zone] then zone = whoNames[zone] end
    if not zones[k] then zoneN = zoneN + 1; if zoneN > ZONE_MAX then zones, zoneN, alias, guildK = {}, 1, {}, {} end end
    zones[k] = { zone = zone, level = (not secret(level)) and num(level) or nil, t = now() }
    local f = k:match("^%S+")
    if f ~= k then if alias[f] == nil or alias[f] == k then alias[f] = k else alias[f] = false end end
end
-- -> { zone, level, t } when fresh, else nil
function Q.ZoneOf(name)
    local k = nkey(name)
    if not k then return nil end
    local e = zones[k] or zones[k:match("^%S+")] or (not k:find(" ", 1, true) and alias[k] and zones[alias[k]]) or nil
    if e and now() - e.t <= ZONE_TTL then return e end
end
local TAGGED = { CHAT_MSG_CHANNEL = true, CHAT_MSG_GUILD = true, CHAT_MSG_OFFICER = true, CHAT_MSG_WHISPER = true }
function Q.ZoneFilter(_, event, msg, author, ...)
    if not (Q.Get("zones") and TAGGED[event]) or secret(msg) or secret(author) or type(msg) ~= "string" then return false end
    if ns.IsMe and ns.IsMe(author) then return false end
    local e = Q.ZoneOf(author)
    if not e then
        if (event == "CHAT_MSG_GUILD" or event == "CHAT_MSG_OFFICER") and nkey(author) and zones[nkey(author)] then
            pc(_G.C_GuildInfo and _G.C_GuildInfo.GuildRoster) -- stale guildmate: the game throttles this
        end
        return false
    end
    local tag = e.level and string.format("%s %.0f", e.zone, e.level) or e.zone
    return false, "|cff9d9d9d[" .. tag .. "]|r " .. msg, author, ...
end
-- online members straight from the client: no "show offline" flip and no sort (this runs on every roster status change)
function Q.NoteRosters()
    for i = 1, math.min(num(pc(_G.GetNumGuildMembers)) or 0, 1000) do
        local name, _, _, level, _, zone, _, _, online = pc(_G.GetGuildRosterInfo, i)
        if not secret(online) and online then
            Q.NoteZone(name, zone, level)
            local k = nkey(name); if k and zones[k] then guildK[k] = true end
        end
    end
end
H.GUILD_ROSTER_UPDATE = function() Q.NoteRosters() end
H.GROUP_ROSTER_UPDATE = function()
    for i = 1, math.min(num(pc(_G.GetNumGroupMembers)) or 0, 40) do
        local name, _, _, level, _, _, zone = pc(_G.GetRaidRosterInfo, i)
        Q.NoteZone(name, zone, level)
    end
end
H.FRIENDLIST_UPDATE = function()
    local F = _G.C_FriendList
    for i = 1, math.min(num(F and pc(F.GetNumFriends)) or 0, 200) do
        local f = pc(F.GetFriendInfoByIndex, i)
        if type(f) == "table" and f.connected then Q.NoteZone(f.name, f.area, f.level) end
    end
end
H.WHO_LIST_UPDATE = function()
    local F = _G.C_FriendList
    for i = 1, math.min(num(F and pc(F.GetNumWhoResults)) or 0, 50) do
        local w = pc(F.GetWhoInfo, i)
        if type(w) == "table" then Q.NoteZone(w.fullName, w.area, w.level) end
    end
end
function Q.WhoNames()
    if whoNames then return whoNames end
    local GD = ns.GD
    local d = GD and GD.Data and GD.Data()
    local w = type(d) == "table" and d.who
    if type(w) ~= "table" then return nil end
    local M = _G.C_Map
    local get = M and M.GetAreaInfo
    local names, zoneName, bad = {}, {}, {}
    for sub, zone in pairs(w) do
        local s = pc(get, sub)
        if zoneName[zone] == nil then zoneName[zone] = pc(get, zone) or false end
        local z = zoneName[zone]
        if type(s) == "string" and s ~= "" and z then
            if names[s] and names[s] ~= z then bad[s] = true end
            names[s] = z
        end
    end
    for s in pairs(bad) do names[s] = nil end
    for _, z in pairs(zoneName) do if z then names[z] = nil end end
    whoNames = names
    return names
end
-- the client's who format -> an anchored pattern, the last placeholder (the area) captured
local function whoPattern(f)
    if type(f) ~= "string" then return nil end
    local parts = {}
    local last = 1
    for a, b in function() local s, e = f:find("%%%d*%$?[sd]", last); return s, e end do
        parts[#parts + 1] = f:sub(last, a - 1):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
        last = b + 1
    end
    if #parts == 0 or last <= #f then return nil end -- the area must be the last thing on the line
    return "^" .. table.concat(parts, ".-", 1, #parts - 1) .. ".-" .. parts[#parts] .. "(.+)$"
end
function Q.WhoFilter(_, _, msg, ...)
    if not Q.Get("who") or secret(msg) or type(msg) ~= "string" or not msg:find("|Hplayer:", 1, true) then return false end
    local area
    for _, k in ipairs({ "WHO_LIST_GUILD_FORMAT", "WHO_LIST_FORMAT" }) do -- by name: a missing global must not end the list
        local p = whoPattern(_G[k])
        area = p and msg:match(p)
        if area then break end
    end
    if not area then return false end
    local names = Q.WhoNames()
    local zone = names and names[area]
    Q.NoteZone(msg:match("|Hplayer:([^|:]+)"), zone or area, msg:match("(%d+)"))
    if not zone then return false end
    return false, msg .. ", " .. zone, ...
end

---------------------------------------------------------------- F264 game settings (CVars)
-- key -> cvar, value while on, label. "Hide" boxes: on writes 0. Rows appear only for CVars this client has.
Q.CVARS = {
    { key = "tutorials", cvar = "showTutorials", on = "0", label = "Turn off the game's tutorial pop-ups" },
    { key = "glow", cvar = "ffxGlow", on = "0", label = "No full-screen glow (also the drunk blur)" },
    { key = "guildNames", cvar = "UnitNamePlayerGuild", on = "0", label = "Hide guild names over heads" },
    { key = "guildTitles", cvar = "UnitNameGuildTitle", on = "0", label = "Hide guild titles over heads" },
    { key = "pvpTitles", cvar = "UnitNamePlayerPVPTitle", on = "0", label = "Hide PvP titles over heads" },
    { key = "petNames", cvar = "UnitNameFriendlyPetName", on = "0", label = "Hide friendly pet names" },
    { key = "guardianNames", cvar = "UnitNameFriendlyGuardianName", on = "0", label = "Hide friendly guardian names" },
    { key = "totemNames", cvar = "UnitNameFriendlyTotemName", on = "0", label = "Hide friendly totem names" },
}
Q.CLIP = { key = "clip", cvar = "ClipCursor", on = "1", label = "Keep the mouse inside the game window in combat" }
Q.SPELL_QUEUE = { 100, 150, 200, 250, 300, 400 }
local function getCVar(k) local C = _G.C_CVar; local v = C and C.GetCVar and pc(C.GetCVar, k); if v == nil then v = pc(_G.GetCVar, k) end return v end
local function setCVar(k, v) local C = _G.C_CVar; if C and C.SetCVar then return pc(C.SetCVar, k, v) end return pc(_G.SetCVar, k, v) end
local pending = {} -- cvar -> value (or false: restore) waiting for the end of combat
local function saved() local d = adb(); d.qolSaved = type(d.qolSaved) == "table" and d.qolSaved or {}; return d.qolSaved end
-- write our value: the player's own value is saved once (a second write never overwrites it)
local function apply(cvar, v)
    if getCVar(cvar) == nil then return end
    if fighting() then pending[cvar] = v; return end
    local s = saved()
    if s[cvar] == nil then s[cvar] = tostring(getCVar(cvar)) end
    setCVar(cvar, v)
end
-- give the player's value back and forget it
local function restore(cvar)
    if fighting() then pending[cvar] = false; return end
    local d = adb()
    local s = type(d.qolSaved) == "table" and d.qolSaved
    if not (s and s[cvar] ~= nil) then return end
    setCVar(cvar, s[cvar]); s[cvar] = nil
    if next(s) == nil then d.qolSaved = nil end
end
-- F331 (Cooldowns.lua): the same save-and-give-back for a CVar of another module
function Q.ApplyCVar(cvar, v) apply(cvar, v) end
function Q.RestoreCVar(cvar) restore(cvar) end
function Q.CVarRows()
    local out = {}
    for _, r in ipairs(Q.CVARS) do if getCVar(r.cvar) ~= nil then out[#out + 1] = r end end
    if getCVar(Q.CLIP.cvar) ~= nil then out[#out + 1] = Q.CLIP end
    return out
end
local function cvarOpts() local o = opts(); o.cvars = type(o.cvars) == "table" and o.cvars or {}; return o.cvars end
function Q.CVarOn(key) return cvarOpts()[key] and true or false end
function Q.SetCVarOpt(key, on)
    cvarOpts()[key] = on and true or nil
    if key == Q.CLIP.key then if not on then restore(Q.CLIP.cvar) end return end -- clipped only while in combat
    for _, r in ipairs(Q.CVARS) do if r.key == key then if on then apply(r.cvar, r.on) else restore(r.cvar) end end end
end
function Q.SetSpellQueue(ms)
    ms = num(ms)
    opts().spellQueue = ms
    if ms then apply("SpellQueueWindow", tostring(math.floor(ms))) else restore("SpellQueueWindow") end
end
function Q.SpellQueue() return num(opts().spellQueue) end
local sessionApplied = false
-- F089 (merged into F203): in a battleground, release the spirit at once (opt in). Never with a self-resurrect on offer, never outside a
-- battleground (spec naowh-pvp.md section 3). RepopMe is not a protected call.
H.PLAYER_DEAD = function()
    if not Q.Get("bgRelease") then return end
    local BG = ns.BGTimers
    local map = num(select(8, pc(_G.GetInstanceInfo)))
    if not (BG and map and BG.MAPS[map]) then return end
    if pc(_G.HasSoulstone) then return end
    pc(_G.RepopMe)
end
H.PLAYER_ENTERING_WORLD = function()
    if Q.ThankClear then Q.ThankClear() end -- the per-player thank-you memory does not survive a loading screen
    local s = adb().qolSaved
    if type(s) == "table" and s[Q.CLIP.cvar] ~= nil and not fighting() then restore(Q.CLIP.cvar) end -- the game crashed mid-fight
    if not sessionApplied then -- the game resets some of these at login (pet names); once per session, a later change stands
        sessionApplied = true
        for _, r in ipairs(Q.CVARS) do if cvarOpts()[r.key] then apply(r.cvar, r.on) end end
        if Q.SpellQueue() then apply("SpellQueueWindow", tostring(math.floor(Q.SpellQueue()))) end
    end
    Q.RealLeave()
end
H.PLAYER_REGEN_DISABLED = function()
    if not cvarOpts()[Q.CLIP.key] or getCVar(Q.CLIP.cvar) == nil then return end
    local s = saved()
    if s[Q.CLIP.cvar] == nil then s[Q.CLIP.cvar] = tostring(getCVar(Q.CLIP.cvar)) end
    setCVar(Q.CLIP.cvar, Q.CLIP.on)
end
H.PLAYER_REGEN_ENABLED = function()
    local s = adb().qolSaved
    if type(s) == "table" and s[Q.CLIP.cvar] ~= nil then restore(Q.CLIP.cvar) end
    local p = pending
    pending = {}
    for cvar, v in pairs(p) do if v then apply(cvar, v) else restore(cvar) end end
end

---------------------------------------------------------------- F154 Tarnished Undermine Real
Q.REAL_ITEM, Q.REAL_CURRENCY = 226404, 3469
Q.REAL_MAPS = { [230] = true, [229] = true, [429] = true, [289] = true, [329] = true } -- BRD, Blackrock Spire, Dire Maul, Scholomance, Stratholme
local real -- {enc, map}
local function instanceMap() return num(select(8, pc(_G.GetInstanceInfo))) end
local function npcOf(guid)
    if type(guid) ~= "string" or secret(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return num(id)
end
local function learn() local d = adb(); d.realLearn = type(d.realLearn) == "table" and d.realLearn or {}; d.realMiss = type(d.realMiss) == "table" and d.realMiss or {}; return d.realLearn, d.realMiss end
local function kills() local c = cdb(); c.realKills = type(c.realKills) == "table" and c.realKills or {}; return c.realKills end
function Q.RealPending() return real end
local function show(on) if Q.RealIcon then pcall(Q.RealIcon, on) end end
function Q.RealClear() real = nil; show(false) end
Q.RealClick = Q.RealClear
H.ENCOUNTER_END = function(enc, _, _, _, success)
    enc = num(enc)
    local map = instanceMap()
    if not enc or num(success) ~= 1 or not (map and Q.REAL_MAPS[map]) then return end
    local k, t = kills(), now()
    if (num(k[enc]) or 0) > t then return end -- killed today already
    local learned, miss = learn()
    if not learned[enc] and (num(miss[enc]) or 0) >= 3 then return end
    k[enc] = t + (num(pc(_G.C_DateAndTime and _G.C_DateAndTime.GetSecondsUntilDailyReset)) or 86400)
    real = { enc = enc, map = map }
    show(true)
end
H.LOOT_OPENED = function()
    if not real then return end
    local learned, miss = learn()
    local hit, npcs = nil, {}
    for i = 1, num(pc(_G.GetNumLootItems)) or 0 do
        local link = tostring(pc(_G.GetLootSlotLink, i) or "")
        local npc = npcOf((pc(_G.GetLootSourceInfo, i)))
        if npc then npcs[npc] = true end
        if link:find("item:" .. Q.REAL_ITEM, 1, true) or link:find("currency:" .. Q.REAL_CURRENCY, 1, true) then hit = npc or true end
    end
    if hit then
        if hit ~= true then learned[real.enc] = hit end
        miss[real.enc] = nil
        return Q.RealClear()
    end
    if learned[real.enc] and npcs[learned[real.enc]] then Q.RealClear() end
end
function Q.RealLeave()
    if not real or instanceMap() == real.map then return end
    local learned, miss = learn()
    if not learned[real.enc] then miss[real.enc] = (num(miss[real.enc]) or 0) + 1 end
    Q.RealClear()
end
-- Reals owned (currency) for the Characters page
function Q.RealsOwned()
    local C = _G.C_CurrencyInfo
    local t = C and C.GetCurrencyInfo and pc(C.GetCurrencyInfo, Q.REAL_CURRENCY)
    local n = type(t) == "table" and num(t.quantity)
    if n then return n end
    local I = ns.Compat
    return num(I and I.ItemCount and I.ItemCount(Q.REAL_ITEM, true))
end
-- learned Real bosses not killed today (nil while none is learned); the daily reset as an absolute time
function Q.RealsLeft()
    local learned = learn()
    local k, t, n, any = kills(), now(), 0, false
    for enc in pairs(learned) do any = true; if (num(k[enc]) or 0) <= t then n = n + 1 end end
    return any and n or nil
end
function Q.RealReset() return now() + (num(pc(_G.C_DateAndTime and _G.C_DateAndTime.GetSecondsUntilDailyReset)) or 86400) end
-- the pulsing icon (top centre); a click hides it
function Q.RealIcon(on)
    local b = Q.icon
    if not b and on and _G.CreateFrame then
        b = _G.CreateFrame("Button", "TorporSimRealReminder", _G.UIParent)
        b:SetSize(40, 40); b:SetPoint("TOP", 0, -120)
        b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetAllPoints()
        local I = ns.Compat
        b.tex:SetTexture((I and I.ItemIcon and I.ItemIcon(Q.REAL_ITEM)) or "Interface\\Icons\\INV_Misc_Coin_17")
        b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal"); b.label:SetPoint("TOP", b, "BOTTOM", 0, -2)
        b.label:SetText(L["Loot the boss: Undermine Real"])
        b:SetScript("OnClick", Q.RealClick)
        b:SetScript("OnEnter", function(self)
            local G = _G.GameTooltip
            if not G then return end
            G:SetOwner(self, "ANCHOR_BOTTOM"); G:SetText(L["Tarnished Undermine Real"])
            G:AddLine(L["This boss drops one Real per character per day. Loot its corpse. Click to hide."], 1, 1, 1, true); G:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        local tt = 0
        b:SetScript("OnUpdate", function(self, dt) tt = tt + (dt or 0); self:SetAlpha(0.55 + 0.45 * math.abs(math.sin(tt * 3))) end)
        Q.icon = b
    end
    if b then if on then b:Show() else b:Hide() end end
end

---------------------------------------------------------------- F088 stranger duel / party-invite decliner, party-only quest share
-- Opt-in (all off by default). A duel request or party invite from someone who is not a guild member, friend (party invites also Battle.net friend's
-- character, by GUID; duels carry only a name) is declined before the popup; group-finder invites (roles proposed) always pass; a secret name or GUID is left to the
-- player. DeclineGroup / CancelDuel are absent-probed (pc tolerates a missing global). Shared quests: only a party member's share
-- is confirmed, never in combat. Never auto-invites (spec naowh-questing-small.md section 1; owner #45).
local function padStyle() local CP = ns.Compat; return CP and CP.GamepadStyle and CP.GamepadStyle() or false end -- the style, not pad support
-- Retail PARTY_INVITE_REQUEST: (inviter, isTank, isHealer, isDamage, isNativeRealm, allowMultipleRoles, inviterGUID, questSessionActive).
-- Roles are only proposed by the group finder, so any true role flag is the primary signal; GetInviteReferralInfo(guid) (4th result
-- isQuickJoin) is a secondary probe. Forever shape unverified (evidence: open questions).
local function finderInvite(guid, ...)
    for i = 1, 3 do if select(i, ...) == true then return true end end
    if guid and type(_G.GetInviteReferralInfo) == "function" then
        local r = { pc(_G.GetInviteReferralInfo, guid) }
        if r[4] == true then return true end
    end
    return false
end
local function guidArg(...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "string" and v:sub(1, 7) == "Player-" then return v end
    end
end
local function knownPlayer(name, guid)
    if trusted(name, guid) then return true end
    local F = _G.C_FriendList
    if F and F.GetFriendInfo and pc(F.GetFriendInfo, name) then return true end
    return false
end
local function strangerCheck(name, guid)
    if name == nil or secret(name) or secret(guid) or padStyle() then return false end
    return not knownPlayer(tostring(name), guid)
end
function Q.StrangerDuel(name)
    if not Q.Get("strangerDuel") or not strangerCheck(name) then return end
    if type(_G.CancelDuel) ~= "function" then return end
    pc(_G.CancelDuel); pc(_G.StaticPopup_Hide, "DUEL_REQUESTED")
end
function Q.StrangerInvite(name, ...)
    for i = 1, select("#", ...) do if secret((select(i, ...))) then return end end
    local guid = guidArg(...)
    if not Q.Get("strangerInvite") or not strangerCheck(name, guid) or finderInvite(guid, ...) then return end
    if type(_G.DeclineGroup) ~= "function" then return end
    pc(_G.DeclineGroup); pc(_G.StaticPopup_Hide, "PARTY_INVITE")
end
function Q.QuestShare(name)
    if not Q.Get("questShare") or fighting() or name == nil or secret(name) then return end
    if pc(_G.UnitInParty, shortName(tostring(name))) ~= true or type(_G.ConfirmAcceptQuest) ~= "function" then return end
    pc(_G.ConfirmAcceptQuest)
end
H.DUEL_REQUESTED = Q.StrangerDuel
H.PARTY_INVITE_REQUEST = Q.StrangerInvite
H.QUEST_ACCEPT_CONFIRM = Q.QuestShare
---------------------------------------------------------------- F280 buff thank-you emote (opt-in, default off)
-- When another player lands a helpful aura on me, I do the /thank emote at them. Out of combat only, never when chat is restricted,
-- one per 30 s overall and one per player per 10 min. Needs a plain (non-secret) source unit that is a player and not me.
-- The emote is the client's own visible emote; the addon sends nothing else and stores no names (rate limits live in memory).
-- Forever API probe: C_ChatInfo.PerformEmote (HasRestrictions) is called from an event, not a click; check in game (evidence).
Q.THANK_GAP, Q.THANK_SAME = 30, 600
local thankAt, thankWho = -1e9, {}
local function restricted()
    local C = _G.C_ChatInfo
    return C and type(C.HasRestrictions) == "function" and pc(C.HasRestrictions) and true or false
end
local function flag(v) return not secret(v) and v and true or false end
local function prune(t)
    for k, v in pairs(thankWho) do if t - v >= Q.THANK_SAME then thankWho[k] = nil end end
end
function Q.ThankAura(unit, info)
    if unit ~= "player" or not Q.Get("thanks") or type(info) ~= "table" or secret(info.isFullUpdate) or info.isFullUpdate or fighting() or restricted() then return end
    local C = _G.C_ChatInfo
    if not (C and type(C.PerformEmote) == "function") then return end
    local t = now()
    if t - thankAt < Q.THANK_GAP then return end
    for _, a in ipairs(type(info.addedAuras) == "table" and info.addedAuras or {}) do
        local src = type(a) == "table" and a.sourceUnit
        if type(src) == "string" and not secret(src) and src ~= "player" and flag(a.isHelpful) and not secret(a.isHarmful) and not a.isHarmful then
            local isP, isMe = pc(_G.UnitIsPlayer, src), pc(_G.UnitIsUnit, src, "player")
            if flag(isP) and not secret(isMe) and not isMe then
                local name = pc(_G.UnitName, src)
                if type(name) == "string" and name ~= "" and not secret(name) and t - (thankWho[name] or -1e9) >= Q.THANK_SAME then
                    if pcall(C.PerformEmote, "THANK", name) then
                        prune(t)
                        thankAt, thankWho[name] = t, t
                        return true
                    end
                    return
                end
            end
        end
    end
end
H.UNIT_AURA = function(unit, info) return Q.ThankAura(unit, info) end
function Q.ThankReset() thankAt, thankWho = -1e9, {} end
function Q.ThankClear() thankWho = {} end
function Q.ThankCount() local n = 0; for _ in pairs(thankWho) do n = n + 1 end return n end

---------------------------------------------------------------- F180 whisper keyword invite (guildmates and friends only)
-- Opt-in, off by default. A whisper that is just "inv" / "layer" (case, spaces and trailing punctuation ignored) from a guildmate, friend or
-- Battle.net friend (in WoW) gets one C_PartyInfo.InviteUnit. Never a stranger (X04), never in combat or chat lockdown, never from a secret
-- name or text, and not when you are in a group and are neither leader nor assistant. Shares the single 2 s action lock (PATTERNS section 5)
-- with every other control that reaches another player; the lock starts only when an invite was actually sent.
local lockT
local function clock() return num(pc(_G.GetTime)) or now() end
local AL = ns.ActionLock or {}
AL.Ready = AL.Ready or function() return lockT == nil or clock() - lockT >= 2 end
AL.Start = AL.Start or function() lockT = clock() end
AL.Try = AL.Try or function() if not AL.Ready() then return false end AL.Start() return true end
ns.ActionLock = AL
Q.KEYWORDS = { inv = true, layer = true }
local function keyword(msg)
    if type(msg) ~= "string" or secret(msg) then return false end
    local w = msg:lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^%s+", ""):gsub("[%s%p]+$", "")
    return Q.KEYWORDS[w] == true
end
local function lockedDown()
    local C = _G.C_ChatInfo
    return fighting() or (C and C.InChatMessagingLockdown and pc(C.InChatMessagingLockdown) == true) or false
end
local function canInvite()
    if pc(_G.IsInGroup) ~= true then return true end
    return pc(_G.UnitIsGroupLeader, "player") == true or pc(_G.UnitIsGroupAssistant, "player") == true
end
local function ownRealm()
    local r = pc(_G.GetRealmName)
    if type(r) ~= "string" or r == "" then r = select(2, pc(_G.UnitName, "player")) end
    return type(r) == "string" and r ~= "" and r:gsub("%s", "") or nil
end
-- the sender's own realm is stripped (roster names are same-realm), another realm's suffix is kept: "Bob-Other" never matches rostered "Bob"
local function rosterName(name)
    local base, realm = name:match("^([^-]+)%-(.+)$")
    local mine = ownRealm()
    if base and mine and realm:gsub("%s", ""):lower() == mine:lower() then return base end
    return name
end
local function friendOrGuild(name, guid)
    if name == nil or secret(name) or secret(guid) then return false end
    name = tostring(name)
    if ns.IsMe and ns.IsMe(name) then return false end
    -- the invite goes to the FULL sender name, so name-only trust is decided on the realm-aware name (not Comm.InGuild: it matches the short name)
    local GI, F, B = _G.C_GuildInfo, _G.C_FriendList, _G.C_BattleNet
    local rn = rosterName(name)
    local spaced = rn:gsub("%-", " ")
    if GI and GI.MemberExistsByName and (pc(GI.MemberExistsByName, rn) or pc(GI.MemberExistsByName, spaced)) then return true end
    if guid and F and F.IsFriend and pc(F.IsFriend, guid) then return true end
    if guid and B and B.GetAccountInfoByGUID and pc(B.GetAccountInfoByGUID, guid) then return true end
    if F and F.GetFriendInfo and (pc(F.GetFriendInfo, rn) or pc(F.GetFriendInfo, name)) then return true end
    return false
end
local function sendInvite(target)
    if not target or lockedDown() or not canInvite() or not AL.Ready() then return false end
    local sh = shortName(target)
    if pc(_G.UnitInParty, target) == true or pc(_G.UnitInRaid, target) == true or pc(_G.UnitInParty, sh) == true or pc(_G.UnitInRaid, sh) == true then return false end
    local P = _G.C_PartyInfo
    local inv = (P and P.InviteUnit) or _G.InviteUnit
    if type(inv) ~= "function" then return false end
    if not pcall(inv, target) then return false end
    AL.Start()
    local X = ns.ChatSocial -- F420: a small "invited (keyword)" note in that DM
    if X and X.OnInvite then pcall(X.OnInvite, target) end
    return true
end
function Q.WhisperInvite(msg, author, ...)
    if not Q.Get("whisperInvite") or not keyword(msg) then return end
    local guid = select(10, ...) -- CHAT_MSG_WHISPER: text, name, lang, chan, target, flags, zoneChanID, chanNum, chanName, unk, lineID, guid
    if not friendOrGuild(author, guid) then return end
    return sendInvite(author)
end
function Q.BNWhisperInvite(msg, _, ...)
    if not Q.Get("whisperInvite") or not keyword(msg) then return end
    local id = select(11, ...) -- BN_CHAT_MSG_WHISPER: text, sender, ..., lineID(12th), bnSenderID(13th)
    id = num(id)
    local B = _G.C_BattleNet
    local info = id and B and B.GetAccountInfoByID and pc(B.GetAccountInfoByID, id)
    local g = type(info) == "table" and info.gameAccountInfo
    if type(g) ~= "table" or g.clientProgram ~= "WoW" or type(g.characterName) ~= "string" or secret(g.characterName) then return end
    local name = g.characterName
    if type(g.realmName) == "string" and g.realmName ~= "" then name = name .. "-" .. g.realmName:gsub("%s", "") end
    return sendInvite(name)
end
H.CHAT_MSG_WHISPER = Q.WhisperInvite
H.BN_CHAT_MSG_WHISPER = Q.BNWhisperInvite

---------------------------------------------------------------- settings rows (Settings.lua calls this under its other rows)
local function check(parent, name, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptQoL_" .. name, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G["TorporSimOptQoL_" .. name .. "Text"]
    if t then t:SetText(L[label]) end
    cb.tooltipText = tip and L[tip] or nil
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetChecked(get())
    return cb
end
Q.DUEL_TIP = "Guild members and friends still get through. A duel request carries only a name, so only names are checked."
function Q.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText(L["Quality of life"])
    local dy = y - 34
    local rows = {
        { "writAuto", "Writs and crates: accept and hand in for me (Shift skips)", "Only Craftsman's Writ and sealed crate quests; never in combat, never when the quest offers a reward choice." },
        { "gossipSkip", "At service NPCs with one option and no quest: go straight to it (Shift skips)", "Vendor, trainer, banker, auctioneer and stable master only; never on an NPC with quests, never the innkeeper, never in combat." },
        { "fastLoot", "Fast loot: take everything from a corpse window (Shift skips)", "Leaves locked items, master-loot windows and items that do not fit your bags in the normal window." },
        { "questProgress", "Party: say my quest progress in party chat", "Off by default. Party only (never a raid), never while chat is locked." },
        { "questProgressDone", "Only when an objective is finished" },
        { "questLevels", "Chat: show the level in quest links", "Off by default. Shown only to you." },
        { "strangerDuel", "Decline duel requests from strangers", Q.DUEL_TIP },
        { "strangerInvite", "Decline party invites from strangers", "Guild, friends, Battle.net friends and group-finder invites still get through. Never invites anyone for you." },
        { "whisperInvite", "Invite guildmates and friends who whisper \"inv\" or \"layer\"", "Only guild members, friends and Battle.net friends in WoW, never strangers; not in combat; at most one invite every 2 s. Off until you tick it." },
        { "questShare", "Accept shared quests from my party members", "Only from your own party, never in combat." },
        { "spam", "Hide gold, boost and port spam in Trade (/tsim spam shows it)", "Never hides you, your group, your guild or your friends." },
        { "spamGeneral", "Also filter General and LookingForGroup" },
        { "zones", "Chat: show a speaker's zone and level when known", "From your guild roster, group, friends and /who results. Nothing is sent." },
        { "thanks", "Say thank you (emote) when another player buffs me", "Off by default. Out of combat only, at most one every 30 seconds and one per player every 10 minutes. Other players see the emote; nothing else is sent." },
        { "bgRelease", "Battlegrounds: release my spirit when I die (not with a self-resurrect)", "Only inside a battleground." },
        { "who", "/who: name the zone after a subzone (Lakeshire, Redridge Mountains)", "Needs TorporSim_Guild." },
    }
    for _, r in ipairs(rows) do
        check(parent, r[1], dy, r[2], function() return Q.Get(r[1]) and true or false end, function(v) Q.Set(r[1], v) end, r[3])
        dy = dy - 28
    end
    -- F272 questing block
    local qh = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    qh:SetPoint("TOPLEFT", 16, dy - 10); qh:SetText(L["Questing (never in combat; Shift stops it)"])
    dy = dy - 34
    for _, r in ipairs({
        { "questAccept", "Accept quests for me", "Opens the first new quest an NPC offers and accepts it. Quests a player shares are accepted too." },
        { "questTurnIn", "Hand in finished quests for me", "Takes the reward when there is no real choice, or your class's saved pick. Alt-click a reward to save it for your class. Quests that cost gold wait for you." },
        { "questShare", "Share new quests with my group", "Once, right after you accept, out of combat. Never a quest someone shared with you." },
        { "questSkipGrey", "Skip grey (low level) quests" },
    }) do
        check(parent, r[1], dy, r[2], function() return Q.Get(r[1]) and true or false end, function(v) Q.Set(r[1], v) end, r[3])
        dy = dy - 28
    end
    check(parent, "questMod", dy, "Shift starts it instead of stopping it", function() return Q.Get("questMod") == "trigger" end,
        function(v) Q.Set("questMod", v and "trigger" or "suspend") end, "Then quests are only accepted and handed in while you hold Shift.")
    dy = dy - 28
    local S = ns.Sell
    if S and S.AutoOpt then
        for _, r in ipairs({ { "sellJunk", "At a merchant: sell grey items and my junk list (Shift skips)" }, { "repair", "At a merchant: repair" },
            { "guildRepair", "Repair with guild funds first (the rest from my gold)" } }) do
            check(parent, "auto_" .. r[1], dy, r[2], function() return S.AutoOpt(r[1]) end, function(v) S.SetAutoOpt(r[1], v) end)
            dy = dy - 28
        end
    end
    local g = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    g:SetPoint("TOPLEFT", 16, dy - 10); g:SetText(L["Game settings (your own values come back when you clear a box)"])
    dy = dy - 34
    for _, r in ipairs(Q.CVarRows()) do
        check(parent, "cvar_" .. r.key, dy, r.label, function() return Q.CVarOn(r.key) end, function(v) Q.SetCVarOpt(r.key, v) end)
        dy = dy - 28
    end
    if getCVar("SpellQueueWindow") ~= nil and ns.Theme and ns.Theme.Button then
        local b
        local function paint() b:SetText(Q.SpellQueue() and string.format(L["Spell queue window: %.0f ms"], Q.SpellQueue()) or L["Spell queue window: game value"]) end
        b = _G.CreateFrame("Button", "TorporSimOptQoL_spellQueue", parent, "UIPanelButtonTemplate")
        b:SetSize(260, 22); b:SetPoint("TOPLEFT", 20, dy - 2)
        b.tooltipText = L["About your ping + 100 ms for melee, + 150 ms for casters. Click steps up, right-click back to the game value."]
        if b.RegisterForClicks then pcall(b.RegisterForClicks, b, "LeftButtonUp", "RightButtonUp") end
        b:SetScript("OnClick", function(_, btn)
            if btn == "RightButton" then Q.SetSpellQueue(nil) else
                local cur, nx = Q.SpellQueue(), Q.SPELL_QUEUE[1]
                for i, v in ipairs(Q.SPELL_QUEUE) do if v == cur then nx = Q.SPELL_QUEUE[i + 1] end end
                Q.SetSpellQueue(nx)
            end
            paint()
        end)
        b:SetScript("OnShow", paint); paint()
        dy = dy - 30
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300)
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("chat.zone_of", { kind = "read", desc = "Where a guildmate was last seen (guild roster, group, friends, /who; this session, 15 min)",
        args = { name = { type = "string", req = true } }, returns = "{ zone, level, age } | nil",
        run = function(a) -- guildmates only: a non-guild player's whereabouts never go up by name
            local k = nkey(a.name); local e = k and guildK[k] and Q.ZoneOf(a.name)
            return e and { zone = e.zone, level = e.level, age = now() - e.t } or nil end })
    TL.Register("chat.who_zone", { kind = "read", desc = "The zone a subzone lies in (e.g. Lakeshire -> Redridge Mountains)",
        args = { subzone = { type = "string", req = true } }, returns = "zone name | nil",
        run = function(a) local n = Q.WhoNames(); return n and n[a.subzone] or nil end })
    TL.Register("chat.set_zones", { kind = "action", desc = "Show speakers' zones in chat and subzone -> zone in /who on or off",
        args = { on = { type = "boolean", req = true } }, run = function(a) Q.Set("zones", a.on); Q.Set("who", a.on); return true end })
    TL.Register("quest.set_progress_lines", { kind = "action", desc = "Say quest progress in party chat on or off (off by default; party only)",
        args = { on = { type = "boolean", req = true } }, run = function(a) Q.Set("questProgress", a.on and true or false); return true end })
    TL.Register("quest.set_levels_in_chat", { kind = "action", desc = "Show the quest level inside quest links in chat on or off (off by default)",
        args = { on = { type = "boolean", req = true } }, run = function(a) Q.Set("questLevels", a.on and true or false); return true end })
    TL.Register("qol.stranger_block", { kind = "action", desc = "Decline strangers' duel requests / party invites and accept quests shared by party members (each on or off)",
        args = { duels = { type = "boolean" }, invites = { type = "boolean" }, quests = { type = "boolean" } },
        run = function(a)
            if a.duels ~= nil then Q.Set("strangerDuel", a.duels) end
            if a.invites ~= nil then Q.Set("strangerInvite", a.invites) end
            if a.quests ~= nil then Q.Set("questShare", a.quests) end
            return true end })
    TL.Register("qol.stranger_status", { kind = "read", desc = "Whether the stranger duel / invite blocker and party quest-share accept are on",
        args = {}, returns = "{ duels, invites, quests }",
        run = function() return { duels = Q.Get("strangerDuel") and true or false, invites = Q.Get("strangerInvite") and true or false, quests = Q.Get("questShare") and true or false } end })
    -- John can only switch it OFF; turning an inviting feature on is the player's own tick in Settings
    TL.Register("qol.whisper_keywords_off", { kind = "action", desc = "Turn the whisper keyword invite (\"inv\", \"layer\") off",
        args = {}, run = function() Q.Set("whisperInvite", false); return true end })
    TL.Register("qol.whisper_status", { kind = "read", desc = "Whether the whisper keyword invite is on",
        args = {}, returns = "{ on }", run = function() return { on = Q.Get("whisperInvite") and true or false } end })
    TL.Register("chat.set_thanks", { kind = "action", desc = "Turn the thank-you emote for other players' buffs on or off (default off)",
        args = { on = { type = "boolean", req = true } }, run = function(a) Q.Set("thanks", a.on); return true end })
    TL.Register("chat.thanks_state", { kind = "read", desc = "Whether the buff thank-you emote is on",
        args = {}, returns = "{ on }", run = function() return { on = Q.Get("thanks") and true or false } end })
    -- F272: John turns the quest automation parts on or off and manages this class's saved reward picks (never takes a reward)
    local QKEY = { accept = "questAccept", hand_in = "questTurnIn", share = "questShare", skip_grey = "questSkipGrey" }
    TL.Register("quest.automation", { kind = "read", desc = "Which quest automation parts are on (accept, hand in, share, skip grey) and the Shift mode",
        returns = "{ accept, hand_in, share, skip_grey, shift = suspend|trigger }",
        run = function()
            local r = { shift = Q.Get("questMod") }
            for k, v in pairs(QKEY) do r[k] = Q.Get(v) and true or false end
            return r
        end })
    TL.Register("quest.set_automation", { kind = "action", desc = "Turn one quest automation part on or off (never runs in combat)",
        args = { what = { type = "enum", values = { "accept", "hand_in", "share", "skip_grey" }, req = true }, on = { type = "boolean", req = true } },
        run = function(a) Q.Set(QKEY[a.what], a.on); return true end })
    TL.Register("quest.picks", { kind = "read", desc = "This class's saved quest reward picks", returns = "{ [questID] = itemID }",
        run = function() local o = {}; for k, v in pairs(Q.Picks()) do o[k] = v end return o end })
    TL.Register("quest.clear_picks", { kind = "action", desc = "Forget this class's saved quest reward picks", returns = "count cleared",
        run = function() return Q.ClearPicks() end })
end

do -- F054 John tools: the settings only. The registry refuses the bare word "loot" in an action name, so it is "quick take".
    local TL2 = ns.Tools
    if TL2 and TL2.Register then
        TL2.Register("qol.service_skips", { kind = "read", desc = "Whether the service gossip skip and fast loot options are on",
            returns = "{ gossipSkip, fastLoot }", run = function() return { gossipSkip = Q.Get("gossipSkip") and true or false, fastLoot = Q.Get("fastLoot") and true or false } end })
        TL2.Register("qol.set_gossip_skip", { kind = "action", desc = "Turn the lone-service-option gossip skip on or off (never on NPCs with quests)",
            args = { on = { type = "boolean", req = true } }, run = function(a) Q.Set("gossipSkip", a.on); return true end })
        TL2.Register("qol.set_quick_take", { kind = "action", desc = "Turn fast loot (take every slot of a corpse window) on or off",
            args = { on = { type = "boolean", req = true } }, run = function(a) Q.Set("fastLoot", a.on); return true end })
    end
end

---------------------------------------------------------------- wiring
function Q.OnEvent(e, ...) local f = H[e]; if f then return f(...) end end
-- UNIT_AURA only for the player (other units' aura events never reach the handler); plain registration if that is unavailable
function Q.RegisterEvents(fr)
    for e in pairs(H) do
        if not (e == "UNIT_AURA" and type(fr.RegisterUnitEvent) == "function" and pcall(fr.RegisterUnitEvent, fr, e, "player")) then
            pcall(fr.RegisterEvent, fr, e)
        end
    end
end
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    Q.RegisterEvents(fr)
    fr:SetScript("OnEvent", function(_, e, ...)
        local G = ns.Governor
        if G and G.Run then G.Run("QoL", Q.OnEvent, e, ...) else pcall(Q.OnEvent, e, ...) end
    end)
    local add = _G.ChatFrame_AddMessageEventFilter
    local addF = (type(_G.ChatFrameUtil) == "table" and _G.ChatFrameUtil.AddMessageEventFilter) or add
    if type(addF) == "function" then
        for _, ev in ipairs(QL_EVENTS) do pcall(addF, ev, function(...) local r = { pcall(Q.QuestLevelFilter, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end return false end) end
    end
    if type(add) == "function" then
        for _, ev in ipairs({ "CHAT_MSG_CHANNEL" }) do pcall(add, ev, function(...) local ok, v = pcall(Q.SpamFilter, ...); return ok and v or false end) end
        local function wrap(f) return function(...) local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end return false end end
        for ev in pairs(TAGGED) do pcall(add, ev, wrap(Q.ZoneFilter)) end -- after the spam filter: a hidden line is never tagged
        pcall(add, "CHAT_MSG_SYSTEM", wrap(Q.WhoFilter))
    end
end

return Q
