-- TorporSim: boss reminders (4.20). Clean room: written from a behaviour spec only, no code or text of any other addon.
-- 1) Undermine coin: some bosses give one Tarnished Undermine Real (item 226404) a day. The boss tooltip (mouse-over), your target and the
--    dungeon views say "Undermine coin: not looted today" or "... looted today". Looted = your coin count (bags + bank, + the currency
--    form if the client has one) rose and the coin came from that boss: the loot window showed it from that corpse (20 s), else the boss of
--    your run killed most recently (5 min) that gives coins and is not yet credited today. Per character in TorporSimCharDB.coin (loot times per npc); a day
--    starts at the client's daily reset (C_DateAndTime / GetQuestResetTime), else at midnight UTC. A boss the loot window showed it from is
--    learned for the account (TorporSimDB.coinBosses). Data: ReminderData.lua (1 = QuestieDB lists the drop, 2 = probably: a level 55+ dungeon boss).
-- 2) Quest items: a boss that drops a quest starter you have not done (right side, level) or a unique objective item of a quest in your log
--    that you do not carry yet: one chat line when you target it (once per boss per session), lines in its tooltip, and one line on entering
--    the instance listing its bosses. Nothing is ever sent to other players. Every client read is pcall'd and secret values read as absent.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local R = {}
ns.Reminders = R
R.COIN, R.CURRENCY = 226404, 3469

local function NS(v) if ns.NoSecret then return ns.NoSecret(v) end return v end
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function now() return NS(pc(_G.GetServerTime)) or NS(pc(_G.time)) or 0 end
local function data() return ns.ReminderData or { coin = {}, drops = {} } end
local function char()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.coin) ~= "table" then c.coin = {} end
    return c.coin
end
local function learned()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.coinBosses) ~= "table" then _G.TorporSimDB.coinBosses = {} end
    return _G.TorporSimDB.coinBosses
end
local function say(msg)
    local f = _G.DEFAULT_CHAT_FRAME
    if f and f.AddMessage then pc(f.AddMessage, f, "|cff33ff99TorporSim|r " .. msg) end
end
function R.NpcOf(guid)
    local kind, id = tostring(guid or ""):match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end

---------------------------------------------------------------- the day
-- start of today's coin day: the client's next daily reset minus a day; a missing or implausible answer (0, > 1 day) -> midnight UTC
function R.DayStart()
    local t = now()
    local D = _G.C_DateAndTime
    local s = NS(pc(D and D.GetSecondsUntilDailyReset)) or NS(pc(_G.GetQuestResetTime))
    if type(s) == "number" and s > 0 and s <= 86400 then return t + s - 86400 end
    return t - t % 86400
end

---------------------------------------------------------------- coin
function R.Coins()
    local n = tonumber(NS(pc(_G.GetItemCount, R.COIN, true))) or 0
    local C = _G.C_CurrencyInfo
    local info = C and NS(pc(C.GetCurrencyInfo, R.CURRENCY))
    if type(info) == "table" then n = n + (tonumber(NS(info.quantity)) or 0) end
    return n
end
-- 1 sure, 2 probably, nil: not a coin boss
function R.Kind(npc)
    if not npc then return nil end
    if learned()[npc] then return 1 end
    return data().coin[npc]
end
function R.Looted(npc)
    local t = npc and char()[npc]
    return type(t) == "number" and t >= R.DayStart()
end
function R.CoinLine(npc)
    local k = R.Kind(npc)
    if not k then return nil end
    if R.Looted(npc) then return "|cff4cc26aUndermine coin: looted today|r" end
    return "|cffffd100Undermine coin: not looted today" .. (k == 2 and " (probably drops)" or "") .. "|r"
end
-- short tag for a boss row in the dungeon views: "" when the boss gives no coin
function R.CoinTag(npc)
    local k = R.Kind(npc)
    if not k then return "" end
    return R.Looted(npc) and "  |cff4cc26acoin: looted|r" or ("  |cffffd100coin: not looted" .. (k == 2 and "?" or "") .. "|r")
end

local loot = nil -- { npc, at }: the loot window showed the coin from this corpse
function R.SawLoot(npc) if npc then loot = { npc = npc, at = now() } end end
-- LOOT_OPENED: the slot holding the coin -> its corpse's npc
function R.OnLootOpened()
    local n = tonumber(NS(pc(_G.GetNumLootItems))) or 0
    for slot = 1, n do
        local link = NS(pc(_G.GetLootSlotLink, slot))
        if type(link) == "string" and link:find("item:" .. R.COIN .. ":", 1, true) then
            local guid = NS(pc(_G.GetLootSourceInfo, slot))
            local npc = R.NpcOf(guid)
            if npc then R.SawLoot(npc); return npc end
        end
    end
end
-- the boss to credit a coin gain to: the loot window's (20 s; seen = true), else the run's last kill within 5 minutes that is a coin boss
-- and not credited today (only a seen coin teaches the account: mail, a quest or a trade after a kill must not)
local function source()
    if loot and now() - loot.at <= 20 then return loot.npc, true end
    local run = ns.Tracker and ns.Tracker.Run and pc(ns.Tracker.Run)
    if type(run) ~= "table" or type(run.kills) ~= "table" then return nil end
    local best, at = nil, nil
    for npc, dt in pairs(run.kills) do
        local t = (tonumber(run.t0) or 0) + (tonumber(dt) or 0)
        if now() - t <= 300 and R.Kind(npc) and not R.Looted(npc) and (not at or t > at) then best, at = npc, t end
    end
    return best
end
function R.OnBag()
    local c = R.Coins()
    local before = R.last
    R.last = c
    if not before or c <= before then return end
    local npc, seen = source()
    if not npc then return end
    char()[npc] = now()
    if seen then learned()[npc] = 1 end
    loot = nil
    if ns.Tracker and ns.Tracker.Refresh then pc(ns.Tracker.Refresh) end
end

---------------------------------------------------------------- quest items
-- the item's unique flag from the client's tooltip data: true / false, nil when the client cannot tell
function R.Unique(item)
    local TI = _G.C_TooltipInfo
    local d = TI and NS(pc(TI.GetItemByID, item))
    if type(d) ~= "table" or type(d.lines) ~= "table" then return nil end
    local u = _G.ITEM_UNIQUE or "Unique"
    for _, l in ipairs(d.lines) do local t = NS(l.leftText); if t == u then return true end end
    return false
end
local function side()
    local f = NS(pc(_G.UnitFactionGroup, "player"))
    return f == "Alliance" and "A" or f == "Horde" and "H" or nil
end
-- reminders for boss npc: { { item, quest, kind, name, qname } }
function R.Missing(npc)
    local out, Q, me, lvl = {}, _G.C_QuestLog or {}, side(), tonumber(NS(pc(_G.UnitLevel, "player"))) or 0
    for _, r in ipairs(npc and data().drops[npc] or {}) do
        local item, quest, kind, s, min = r[1], r[2], r[3], r[4], r[5] or 0
        local have = (tonumber(NS(pc(_G.GetItemCount, item, true))) or 0) > 0
        local done = NS(pc(Q.IsQuestFlaggedCompleted, quest)) == true
        local inLog = NS(pc(Q.GetLogIndexForQuestID, quest)) ~= nil
        local want
        if kind == "s" then want = not have and not done and not inLog and (not s or not me or s == me) and lvl >= min
        else want = inLog and not have and NS(pc(Q.IsComplete, quest)) ~= true and R.Unique(item) ~= false end
        if want then out[#out + 1] = { item = item, quest = quest, kind = kind, name = r[6] ~= "" and r[6] or nil, qname = r[7] } end
    end
    return out
end
local function itemName(m) return NS(pc(_G.GetItemInfo, m.item)) or m.name or ("item " .. m.item) end
function R.QuestText(m)
    if m.kind == "s" then return string.format("|cffffd100Quest item: %s starts %s|r", itemName(m), m.qname ~= "" and m.qname or ("quest " .. m.quest)) end
    return string.format("|cffffd100Quest item: %s for %s (you don't have it yet)|r", itemName(m), m.qname ~= "" and m.qname or ("quest " .. m.quest))
end

---------------------------------------------------------------- where it shows
-- tooltip lines for a unit (mouse-over): the coin line, then the quest items
function R.UnitLines(unit)
    local npc = R.NpcOf(NS(pc(_G.UnitGUID, unit)))
    local out = {}
    local c = R.CoinLine(npc)
    if c then out[#out + 1] = c end
    for _, m in ipairs(R.Missing(npc)) do out[#out + 1] = R.QuestText(m) end
    return out
end
local saidBoss = {}
function R.OnTarget(unit)
    local npc = R.NpcOf(NS(pc(_G.UnitGUID, unit or "target")))
    if not npc or saidBoss[npc] then return end
    local lines = {} -- quest items only: the coin line stays in the tooltip and the dungeon views (one chat line per coin boss is noise)
    for _, m in ipairs(R.Missing(npc)) do lines[#lines + 1] = R.QuestText(m) end
    if #lines == 0 then return end
    saidBoss[npc] = true
    local name = NS(pc(_G.UnitName, unit or "target"))
    for _, l in ipairs(lines) do say((name and (name .. ": ") or "") .. l) end
end
local saidZone = {}
-- one line on entering instance zone z (ns.Instances): coin bosses still open today, then each boss's quest items
function R.OnEnter(z)
    local inst = z and ns.Instances and ns.Instances[z]
    if not inst or saidZone[z] then return end
    saidZone[z] = true
    local open, total, items = 0, 0, {}
    for _, b in ipairs(inst[2] or {}) do
        if R.Kind(b[1]) then total = total + 1; if not R.Looted(b[1]) then open = open + 1 end end
        for _, m in ipairs(R.Missing(b[1])) do items[#items + 1] = string.format("%s (%s)", itemName(m), b[2]) end
    end
    local parts = {}
    if total > 0 then parts[#parts + 1] = string.format("Undermine coin: %d of %d bosses not looted today", open, total) end
    if #items > 0 then parts[#parts + 1] = "quest items to get: " .. table.concat(items, ", ") end
    if #parts > 0 then say(inst[1] .. ": " .. table.concat(parts, "; ")) end
end
-- boss name -> npc id (Data.lua's instance lists), for views that only know names; the named instance first (a name in two instances)
function R.NpcByName(name, instName)
    if not name then return nil end
    local any
    for _, inst in pairs(ns.Instances or {}) do for _, b in ipairs(inst[2] or {}) do
        if b[2] == name then if inst[1] == instName then return b[1] end; any = any or b[1] end
    end end
    return any
end

---------------------------------------------------------------- wiring
local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end
function R.HookTips()
    if R.hooked then return end
    R.hooked = true
    local add = function(tip, unit) for _, l in ipairs(R.UnitLines(unit)) do tip:AddLine(l) end end
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType and E.TooltipDataType.Unit then
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Unit, function(tip)
            GW("Reminders", function() if tip == _G.GameTooltip then local _, unit = tip:GetUnit(); if unit then add(tip, unit) end end end)()
        end)
    elseif _G.GameTooltip and _G.GameTooltip.HookScript then
        pcall(_G.GameTooltip.HookScript, _G.GameTooltip, "OnTooltipSetUnit", function(t) pcall(function() local _, unit = t:GetUnit(); if unit then add(t, unit) end end) end)
    end
end
function R.OnEvent(e)
    if e == "PLAYER_TARGET_CHANGED" then R.OnTarget("target")
    elseif e == "LOOT_OPENED" or e == "LOOT_READY" then R.OnLootOpened()
    elseif e == "BAG_UPDATE_DELAYED" or e == "CURRENCY_DISPLAY_UPDATE" then R.OnBag()
    elseif e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" then
        if R.last == nil then R.last = R.Coins() end -- the login baseline: coins you already own are no gain
        local z = ns.Tracker and ns.Tracker.CurrentZone and pc(ns.Tracker.CurrentZone)
        if z then R.OnEnter(z) end
    end
end
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_TARGET_CHANGED", "LOOT_OPENED", "LOOT_READY", "BAG_UPDATE_DELAYED", "CURRENCY_DISPLAY_UPDATE" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", GW("Reminders", function(_, e) R.OnEvent(e) end))
    R.HookTips()
end
